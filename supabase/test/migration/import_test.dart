import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:postgres/postgres.dart';
import 'package:supabase/supabase.dart'
    show AdminUserAttributes, SupabaseClient;
import 'package:test/test.dart';
import 'package:uuid/uuid.dart';

import '../../tool/migration/import.dart';
import '../rls/local_supabase.dart';

void main() {
  const uuid = Uuid();
  late Connection db;
  late SupabaseClient supabase;
  late String project, email;
  late Json user, team, input;
  late Json config;

  setUp(() async {
    config = await localConfig;
    project = 'synthetic-${uuid.v4()}';
    email = '$project@example.test';
    db = await Connection.openFromUrl('${config['DB_URL']}?sslmode=disable');
    supabase = SupabaseClient(
      config['API_URL'] as String,
      config['SERVICE_ROLE_KEY'] as String,
    );
    user = {
      'uid': 'u1',
      'email': email,
      'emailVerified': true,
      'disabled': false,
    };
    team = {
      'id': 'old-team',
      'members': ['u1'],
      'name': 'Import fixture',
      'lastRunNumber': 42,
      'repositories': [
        {
          'name': 'example/app',
          'host': 'github.com',
          'branch': 'main',
          'appId': 123,
          'ownerId': 55,
          'installationId': 90,
          'repositoryId': Random.secure().nextInt(1000000000) + 10000,
        },
      ],
      'secrets': [
        {
          'name': 'APP_CONFIG',
          'scope': 'team',
          'version': '1',
          'ref': 'config',
        },
        {
          'name': 'SIGNING',
          'scope': 'release',
          'repository': 'example/app',
          'workflows': ['genuineci/release.dart'],
          'version': '2',
          'ref': 'key',
        },
      ],
      'history': [
        {
          'id': 'old-job',
          'number': 40,
          'repository': 'example/app',
          'workflow': 'CI',
          'status': 'succeeded',
          'startedAt': DateTime.now()
              .toUtc()
              .subtract(const Duration(hours: 1))
              .toIso8601String(),
          'finishedAt': DateTime.now()
              .toUtc()
              .subtract(const Duration(minutes: 55))
              .toIso8601String(),
          'redacted': true,
          'logs': [
            {'stream': 'stdout', 'text': '[masked]'},
          ],
        },
      ],
    };
    input = {
      'manifest': {
        'version': 1,
        'project': project,
        'users': [user],
        'teams': [team],
      },
      'secrets': {'config': uuid.v4(), 'key': uuid.v4()},
    };
    addTearDown(() async {
      await db.execute(
        r'delete from public.teams where id in (select team_id from private.firebase_teams where project=$1)',
        parameters: [project],
      );
      await db.execute(
        r'delete from private.firebase_jobs where project=$1',
        parameters: [project],
      );
      await db.execute(
        r'delete from private.firebase_teams where project=$1',
        parameters: [project],
      );
      final users = await db.execute(
        r'select id from auth.users where email=$1',
        parameters: [email],
      );
      for (final row in users) {
        await supabase.auth.admin.deleteUser(row.single as String);
      }
      await db.execute(
        r'delete from private.firebase_users where project=$1',
        parameters: [project],
      );
      await supabase.dispose();
      await db.close();
    });
  });
  Future<Report> apply() =>
      migrate(input, db, admin: supabase.auth.admin, apply: true);
  Future<int> teamCount() async => (await db.execute(
    r'select team_id from private.firebase_teams where project=$1',
    parameters: [project],
  )).length;

  test(
    'preview has no side effects; import binds confirmed identities, private secrets, inert GitHub and historical rows',
    () async {
      final plan = await migrate(input, db);
      expect(plan.accounts, 1);
      expect(plan.teams, 1);
      expect(await teamCount(), 0);
      expect(
        await db.execute(
          r'select id from auth.users where email=$1',
          parameters: [email],
        ),
        isEmpty,
      );
      final report = await apply();
      expect(report.quarantine, isEmpty);
      expect(report.jobs, 1);
      expect(report.credentials, 2);
      final summary = jsonEncode(report.json(true));
      expect(summary, isNot(contains(email)));
      expect(summary, isNot(contains((input['secrets'] as Json)['key'])));
      final row = (await db.execute(
        r'''select t.team_id,u.user_id,a.email_confirmed_at is not null,r.needs_authorization,r.linux_ci,
      b.first_number,j.status::text,l.entries->0->>'text',
      (select count(*) from public.team_secrets s join private.team_secret_values v on s.id=v.secret_id
        join vault.secrets vs on v.vault_id=vs.id where s.team_id=t.team_id),
      (select count(*) from public.team_secrets s join private.delivery_secrets d on d.secret_id=s.id where s.team_id=t.team_id),
      (select count(*) from private.build_requests q where q.team_id=t.team_id)
      from private.firebase_teams t join public.team_members m using(team_id)
      join private.firebase_users u on u.user_id=m.user_id and t.project=u.project
      join auth.users a on a.id=u.user_id join public.github_repositories r on r.team_id=t.team_id
      join private.build_number_floors b on b.team_id=t.team_id
      join public.build_jobs j on j.team_id=t.team_id join public.build_log_chunks l on l.team_id=t.team_id
      where t.project=$1''',
        parameters: [project],
      )).single;
      expect(row.skip(2), [
        true,
        true,
        false,
        43,
        'succeeded',
        '[masked]',
        2,
        1,
        0,
      ]);
      expect((await apply()).replayed, 1);
      await db.execute(
        r'delete from public.team_members where team_id=$1',
        parameters: [row[0]],
      );
      expect((await apply()).replayed, 1);
      expect(
        await db.execute(
          r'select 1 from public.team_members where team_id=$1',
          parameters: [row[0]],
        ),
        isEmpty,
      );
      team['name'] = 'Replaced';
      expect((await apply()).quarantine, isNotEmpty);
      await db.execute(
        r'delete from public.teams where id=$1',
        parameters: [row[0]],
      );
      team['name'] = 'Import fixture';
      expect((await apply()).quarantine, isNotEmpty);
      expect(
        await db.execute(
          r'select 1 from public.teams where id=$1',
          parameters: [row[0]],
        ),
        isEmpty,
      );
    },
  );
  test(
    'disabled, unverified and ambiguous users cannot create memberships',
    () async {
      for (final key in ['disabled', 'emailVerified']) {
        user[key] = key == 'disabled';
        final report = await apply();
        expect(report.quarantine, hasLength(2));
        expect(await teamCount(), 0);
        user[key] = key != 'disabled';
      }
      (input['manifest'] as Json)['users'] = [
        user,
        {...user, 'uid': 'u2'},
      ];
      expect((await apply()).quarantine, hasLength(3));
      expect(await teamCount(), 0);
    },
  );
  test(
    'existing users require an approved matching verified UUID; one invalid secret rolls back the team',
    () async {
      final existing = await supabase.auth.admin.createUser(
        AdminUserAttributes(email: email, emailConfirm: true),
      );
      expect((await apply()).quarantine, hasLength(2));
      user['supabaseId'] = existing.user!.id;
      final first = (team['secrets'] as List).last as Json;
      first['name'] = 'PATH';
      expect((await apply()).quarantine, hasLength(1));
      expect(await teamCount(), 0);
      first['name'] = 'SIGNING';
      expect((await apply()).teams, 1);
    },
  );
  test(
    'resumes a reservation after Auth creation and drops expired logs',
    () async {
      final reservation = (await db.execute(
        r'''insert into private.firebase_users(project,firebase_uid)
        values($1,'u1') returning reservation''',
        parameters: [project],
      )).single.single;
      final auth = await supabase.auth.admin.createUser(
        AdminUserAttributes(
          email: email,
          emailConfirm: true,
          appMetadata: {'genuineci_import': reservation},
        ),
      );
      ((team['history'] as List).single
          as Json)['logsExpireAt'] = DateTime.now()
          .toUtc()
          .subtract(const Duration(minutes: 1))
          .toIso8601String();
      expect((await apply()).teams, 1);
      final result = (await db.execute(
        r'''select u.user_id,u.provisioned,
          (select count(*) from public.build_log_chunks l where l.team_id=t.team_id)
          from private.firebase_users u join private.firebase_teams t using(project)
          where project=$1''',
        parameters: [project],
      )).single;
      expect(result, [auth.user!.id, true, 0]);
      expect((await apply()).replayed, 1);
    },
  );
  test('quarantines all teams claiming the same repository', () async {
    (input['manifest'] as Json)['teams'] = [
      team,
      {...team, 'id': 'other-team', 'history': []},
    ];
    final report = await migrate(input, db);
    expect(report.quarantine, hasLength(2));
    expect(report.teams, 0);
  });
  test(
    'the CLI accepts the reviewed source bundle through local Auth and replays it cleanly',
    () async {
      final source = {
        'project': project,
        'auth': {
          'users': [user],
        },
        'dataConnect': {
          'teams': [
            {'id': 'legacy', 'name': 'CLI test', 'runNumber': '10'},
          ],
          'teamMembers': [
            {'teamId': 'legacy', 'userId': 'u1'},
          ],
          'gitHubConnections': [],
          'secretReferences': [],
          'buildJobs': [],
          'buildRuns': [],
        },
      };
      for (final stage in ['dry-run', 'apply', 'replay']) {
        final proc = await Process.start(
          Platform.resolvedExecutable,
          ['tool/migration/import.dart', if (stage != 'dry-run') '--apply'],
          environment: {
            'MIGRATION_DB_URL': '${config['DB_URL']}?sslmode=disable',
            if (stage != 'dry-run') ...{
              'MIGRATION_AUTH_URL': '${config['API_URL']}/auth/v1',
              'MIGRATION_AUTH_SERVICE_KEY':
                  config['SERVICE_ROLE_KEY'] as String,
              'MIGRATION_API_KEY': config['ANON_KEY'] as String,
            },
          },
        );
        final out = proc.stdout.transform(utf8.decoder).join();
        final errors = proc.stderr.transform(utf8.decoder).join();
        proc.stdin.write(jsonEncode(source));
        await proc.stdin.close();
        expect(await proc.exitCode, 0);
        expect((await errors).isEmpty, isTrue);
        final report = jsonDecode(await out) as Json;
        expect(report['quarantine'], isEmpty);
        expect(report['replayedTeams'], stage == 'replay' ? 1 : 0);
        expect(await teamCount(), stage == 'dry-run' ? 0 : 1);
      }
    },
  );
  test(
    'CLI rejects passwords silently and exits nonzero on malformed input',
    () async {
      user['password'] = 'synthetic-forbidden';
      final process = await Process.start(
        Platform.resolvedExecutable,
        ['tool/migration/import.dart'],
        environment: {
          'MIGRATION_DB_URL': '${config['DB_URL']}?sslmode=disable',
        },
      );
      final out = process.stdout.transform(utf8.decoder).join();
      final errors = process.stderr.transform(utf8.decoder).join();
      process.stdin.write(jsonEncode(input));
      await process.stdin.close();
      expect(await process.exitCode, 1);
      final text = (await out) + (await errors);
      expect(text, isNot(contains('synthetic-forbidden')));
      expect(text, isNot(contains(email)));
      expect(text, isNot(contains((input['secrets'] as Json)['key'])));
    },
  );
}
