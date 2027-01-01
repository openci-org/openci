import 'dart:convert';

import 'package:postgres/postgres.dart';
import 'package:supabase/supabase.dart';
import 'package:test/test.dart';

import 'local_supabase.dart';
import 'team_fixture.dart';

void main() {
  final fixture = TeamFixture();
  final denied = throwsA(
    isA<PostgrestException>().having((e) => e.code, 'SQLSTATE', '42501'),
  );
  late Connection db;

  Future<Map<String, dynamic>> dashboard(SupabaseClient client) =>
      client.rpc('admin_dashboard');

  Future<void> asAdmin(TxSession tx) async {
    await tx.execute('set local role authenticated');
    await tx.execute(
      r"select set_config('request.jwt.claim.sub',$1,true)",
      parameters: [fixture.aliceId],
    );
  }

  Future<void> notifications(SupabaseClient client) => client.rpc(
    'admin_set_notifications',
    params: {
      'p_first_ci': false,
      'p_streak': false,
      'p_every': true,
      'p_recovered': true,
    },
  );

  setUpAll(() async {
    await fixture.setUp();
    db = await Connection.openFromUrl(
      '${(await localConfig)['DB_URL']}?sslmode=disable',
    );
    addTearDown(db.close);
    await db.execute(
      r'insert into private.admin_users(user_id,is_admin) values ($1,true)',
      parameters: [fixture.aliceId],
    );
  });

  test('Neither anonymous users nor members can access operations', () async {
    await fixture.bob.auth.updateUser(UserAttributes(data: {'is_admin': true}));
    await fixture.bob.auth.refreshSession();
    expect(await fixture.bob.rpc('is_platform_admin'), isFalse);
    for (final client in [fixture.anon, fixture.bob]) {
      await expectLater(dashboard(client), denied);
      await expectLater(notifications(client), denied);
      await expectLater(
        client.rpc('admin_set_contact', params: {'p_user_id': fixture.bobId}),
        denied,
      );
      await expectLater(
        client.rpc(
          'admin_reset_usage',
          params: {
            'p_team_id': fixture.bobTeam,
            'p_month': '2027-01-01',
            'p_linux': 2,
            'p_macos': 1,
            'p_credit': 0,
          },
        ),
        denied,
      );
      await expectLater(
        client.schema('private').from('admin_users').insert({
          'user_id': fixture.bobId,
          'is_admin': true,
        }),
        throwsA(
          isA<PostgrestException>().having(
            (e) => e.code,
            'private schema',
            anyOf('PGRST106', '42501'),
          ),
        ),
      );
    }
  });

  test('Changing the account email does not transfer the grant', () async {
    await db.runTx((tx) async {
      await tx.execute(
        r"update auth.users set email = id::text || '@example.test' where id=$1",
        parameters: [fixture.aliceId],
      );
      await asAdmin(tx);
      final role = await tx.execute('select public.is_platform_admin()');
      expect(role.single.first, isFalse);
      await tx.rollback();
    });
  });

  test('Revocation applies immediately to an existing session', () async {
    final client = fixture.alice;
    expect(await client.rpc('is_platform_admin'), isTrue);
    await db.execute(
      r'update private.admin_users set is_admin=false where user_id=$1',
      parameters: [fixture.aliceId],
    );
    addTearDown(
      () => db.execute(
        r'update private.admin_users set is_admin=true where user_id=$1',
        parameters: [fixture.aliceId],
      ),
    );
    expect(await client.rpc('is_platform_admin'), isFalse);
    await expectLater(dashboard(client), denied);
    await expectLater(notifications(client), denied);
  });

  test(
    'Cross-team failures expose diagnostics without logs or secrets',
    () async {
      final client = fixture.alice;
      final job = await fixture.createBuild(fixture.bobTeam);
      await db.execute(
        r"""with job as (
        update public.build_jobs set status='failed',finished_at=now(),
          repository_full_name='org/app',workflow_name='Test',run_number=17
          where id=$1 returning id
      ), run as (
        update public.build_runs set status='failed',finished_at=now()
          where job_id in (select id from job) returning id
      ) update public.build_steps set status='failed',exit_code=42,finished_at=now()
        where run_id in (select id from run)""",
        parameters: [job],
      );
      await db.execute(
        r"""select private.manage_team_secret($1,$2,'create',null,'HIDDEN_KEY','redacted-fixture-value')""",
        parameters: [fixture.bobId, fixture.bobTeam],
      );
      final data = await dashboard(client);
      final run = (data['runs'] as List).singleWhere((r) => r['jobId'] == job);
      expect(run['repository'], 'org/app');
      expect(run['attempt'], isNull);
      expect(run['email'], fixture.bob.auth.currentUser!.email);
      expect(run['step'], 1);
      expect(run['exitCode'], 42);
      expect(run['contacted'], isFalse);
      expect(jsonEncode(data), isNot(contains('redacted-fixture-value')));
      expect(jsonEncode(data), isNot(contains('hello')));
      expect(
        await client.from('build_log_chunks').select().eq('run_id', run['id']),
        isEmpty,
      );
      await client.rpc('admin_set_contact', params: {'p_run_id': run['id']});
      final saved = await dashboard(client);
      expect(
        (saved['runs'] as List).singleWhere(
          (r) => r['jobId'] == job,
        )['contacted'],
        isTrue,
      );
    },
  );

  test(
    'Only retries of the same delivery and workflow advance the attempt',
    () async {
      // Exercise the actual queue and retry functions without dispatching any work.
      await db.runTx((tx) async {
        final team = fixture.aliceTeam;
        final event = TeamFixture.uuid.v4();
        final other = TeamFixture.uuid.v4();
        await tx.execute(
          r"""with repo as (
          insert into public.github_repositories
            (team_id,host,app_id,installation_id,repository_id,owner_id,full_name,default_branch,linux_ci)
          values ($1,$2,1,2,3,4,'org/app','main',true) returning *
        ), events as (
          insert into private.github_deliveries(delivery_id) values ($3),($4) returning delivery_id
        )
        insert into private.github_events
          (delivery_id,team_id,host,app_id,installation_id,repository_id,full_name,source)
        select delivery_id,team_id,host,app_id,installation_id,repository_id,full_name,'{"pullNumber":7}'
        from repo cross join events""",
          parameters: [team, '$team.example.test', event, other],
        );
        Future<Object?> schedule(
          String delivery,
          String path,
        ) async => (await tx.execute(
          r"select private.schedule_workflow($1,$2,'Test',null,repeat('a',40),null,false)",
          parameters: [delivery, path],
        )).single.first;

        final original = await schedule(event, 'openci/ci.dart');
        final sibling = await schedule(event, 'openci/lint.dart');
        final unrelated = await schedule(other, 'openci/ci.dart');
        await tx.execute(
          r"update public.build_jobs set status='failed',finished_at=now() where id=$1",
          parameters: [original],
        );
        await asAdmin(tx);
        final retry = (await tx.execute(
          r'select public.retry_build($1)',
          parameters: [original],
        )).single.first;
        await tx.execute('reset role');
        await tx.execute(
          r"""with finished as (
            update public.build_jobs set finished_at=now(),
              status=case when id=$2 then 'succeeded' else 'failed' end::public.build_status
            where team_id=$1 returning team_id,id,status,finished_at
          )
          insert into public.build_runs(team_id,job_id,status,finished_at)
          select team_id,id,status,finished_at from finished""",
          parameters: [team, retry],
        );
        await asAdmin(tx);
        final rows = await tx.execute(
          "select public.admin_dashboard()->'runs'",
        );
        final runs = rows.single.first as List;
        expect(jsonEncode(runs), isNot(contains(event)));
        expect(
          {
            for (final row in runs)
              if (row['teamId'] == team) row['jobId']: row['attempt'],
          },
          {original: 1, sibling: 1, unrelated: 1, retry: 2},
        );
        await tx.rollback();
      });
    },
  );

  test(
    'Admin can follow up with verified signups and save preferences',
    () async {
      final pending = await fixture.createAccount(verified: false);
      final user = await fixture.createAccount();
      final client = fixture.alice;
      await expectLater(
        client.rpc('admin_set_contact', params: {'p_user_id': pending.id}),
        denied,
      );
      await client.rpc('admin_set_contact', params: {'p_user_id': user.id});
      await notifications(client);
      final data = await dashboard(client);
      final signup = (data['users'] as List).singleWhere(
        (u) => u['id'] == user.id,
      );
      expect(signup['stage'], 'github');
      expect(signup['contacted'], isTrue);
      expect(data['unverified'], greaterThanOrEqualTo(1));
      expect(data['unverifiedStale'], lessThan(data['unverified']));
      expect(jsonEncode(data), isNot(contains(pending.email!)));
      expect(data['preferences'], {
        'firstCi': false,
        'streak': false,
        'every': true,
        'recovered': true,
      });
    },
  );

  test(
    'Usage and credits are scoped to the billing mode and Japan month',
    () async {
      await db.runTx((tx) async {
        await tx.execute("update private.billing_settings set mode='shadow'");
        await tx.execute(
          r"""with m as (
          select date_trunc('month',now() at time zone 'Asia/Tokyo') at time zone 'Asia/Tokyo' as start
        )
        insert into private.billing_runs(run_id,job_id,team_id,mode,machine,started_at,observed_at)
        select gen_random_uuid(),gen_random_uuid(),$1,mode,machine,start+lo,start+hi
        from m cross join (values
          ('shadow','linux-medium',interval '-1 minute',interval '61 seconds'),
          ('shadow','macos-latest',interval '0',interval '1 minute'),
          ('live','macos-latest',interval '0',interval '5 minutes')
        ) as cases(mode,machine,lo,hi)""",
          parameters: [fixture.bobTeam],
        );
        await asAdmin(tx);
        Future<Map<String, dynamic>> readUsage() async {
          final result = await tx.execute(
            "select public.admin_dashboard()->'usage'",
          );
          return (result.single.first as List).singleWhere(
            (row) => row['teamId'] == fixture.bobTeam,
          );
        }

        Future<void> credit(int linux) => tx.execute(
          r"""select public.admin_reset_usage(
            $1,date_trunc('month',now() at time zone 'Asia/Tokyo')::date,$2,1,0)""",
          parameters: [fixture.bobTeam, linux],
        );

        final usage = await readUsage();
        expect(usage['linux'], 2);
        expect(usage['macos'], 1);
        expect(usage['amount'], 1.2);
        expect(usage['members'], 1);
        expect(usage['credit'], 0);
        expect((usage['breakdown'] as List).single['linux'], 1.02);

        await tx.execute('savepoint stale');
        await expectLater(
          credit(1),
          throwsA(
            isA<ServerException>().having((e) => e.code, 'SQLSTATE', '22023'),
          ),
        );
        await tx.execute('rollback to stale');
        await credit(2);
        await credit(2);
        final credited = await readUsage();
        expect(credited['credit'], 1);
        expect(credited['credits'], hasLength(1));
        expect(credited['linux'], 2);
        expect(credited['macos'], 1);
        await tx.rollback();
      });
    },
  );
}
