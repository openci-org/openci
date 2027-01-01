import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import '../../tool/migration/cutover.dart';
import '../rls/local_supabase.dart';
import '../rls/team_fixture.dart';

void main() {
  late Connection db;
  late Map<String, dynamic> review, repo;
  late String team, host;
  final invalid = throwsA(isA<FormatException>());
  Future<void> apply([Cutover action = Cutover.activate]) =>
      cutover(db, review, action, apply: true);

  setUp(() async {
    final fixture = TeamFixture();
    await fixture.setUp();
    team = fixture.aliceTeam;
    host = '$team.example.test';
    db = await Connection.openFromUrl(
      '${(await localConfig)['DB_URL']}?sslmode=disable',
    );
    addTearDown(db.close);
    await db.execute(
      r'''
      insert into private.firebase_teams(project,firebase_team_id,team_id,manifest_digest)
        values('synthetic',$2,$1,repeat('a',64))''',
      parameters: [team, team],
    );
    addTearDown(() async {
      await db.execute(
        r'delete from private.github_events where team_id=$1',
        parameters: [team],
      );
      await db.execute(
        r'delete from private.github_deliveries where delivery_id=$1',
        parameters: [team],
      );
      await db.execute(
        r'delete from private.firebase_teams where team_id=$1',
        parameters: [team],
      );
    });
    await db.execute(
      r'''
      insert into public.github_repositories
        (host,team_id,app_id,installation_id,repository_id,owner_id,full_name,default_branch,
         needs_authorization,linux_workflows,macos_workflows)
        values ($1,$2,10,11,12,13,'org/app','main',true,'{}','{}')''',
      parameters: [host, team],
    );
    repo = {
      'host': host,
      'appId': 10,
      'installationId': 11,
      'repositoryId': 12,
      'ownerId': 13,
      'name': 'org/app',
      'branch': 'main',
      'linuxWorkflows': ['genuineci/ci.dart'],
      'macosWorkflows': ['genuineci/app/build.dart'],
    };
    review = {
      'project': 'synthetic',
      'firebaseTeamId': team,
      'teamId': team,
      'legacyDisabled': true,
      'repositories': [repo],
    };
  });

  Future<void> authorize() => db.runTx((tx) async {
    await tx.execute('set local role genuineci_github_connector');
    await tx.execute(
      r'''update public.github_repositories
      set needs_authorization=false, verified_at=now() where team_id=$1''',
      parameters: [team],
    );
  });
  Future<List<Object?>> state([int id = 12]) async => (await db.execute(
    r'''
    select linux_ci,needs_authorization,linux_workflows,macos_workflows
    from public.github_repositories where team_id=$1 and repository_id=$2''',
    parameters: [team, id],
  )).single;

  Future<void> addWeb() async {
    await db.execute(
      r'''
      insert into public.github_repositories
        (host,team_id,app_id,installation_id,repository_id,owner_id,full_name,default_branch,
         needs_authorization,linux_workflows,macos_workflows)
        values ($1,$2,10,11,20,13,'org/web','main',true,'{}','{}')''',
      parameters: [host, team],
    );
  }

  test(
    'activation is opt-in after reauthorization and rollback restores the hold',
    () async {
      await expectLater(apply(), invalid);
      await db.execute(
        r'''update public.github_repositories set needs_authorization=false,
             verified_at='2000-01-01' where team_id=$1''',
        parameters: [team],
      );
      await expectLater(apply(), invalid);
      await authorize();
      review['legacyDisabled'] = false;
      await cutover(db, review, Cutover.activate);
      await expectLater(apply(), invalid);
      expect(await state(), [false, false, [], []]);
      review['legacyDisabled'] = true;
      await apply();
      expect(await state(), [
        true,
        false,
        repo['linuxWorkflows'],
        repo['macosWorkflows'],
      ]);
      await expectLater(apply(), invalid);
      final previous = repo['linuxWorkflows'];
      repo['linuxWorkflows'] = ['genuineci/different.dart'];
      await expectLater(apply(Cutover.rollback), invalid);
      repo['linuxWorkflows'] = previous;
      await apply(Cutover.rollback);
      expect(await state(), [false, true, [], []]);
      await expectLater(apply(), invalid);
      await authorize();
      await apply();
    },
  );

  test(
    'exact team, immutable GitHub IDs, name, branch and explicit grants required',
    () async {
      await authorize();
      review['firebaseTeamId'] = 'wrong';
      await expectLater(apply(), invalid);
      review['firebaseTeamId'] = team;
      review['project'] = 'other';
      await expectLater(apply(), invalid);
      review['project'] = 'synthetic';
      for (final field in <String, dynamic>{
        'host': 'elsewhere.test',
        'appId': 15,
        'installationId': 17,
        'repositoryId': 18,
        'ownerId': 19,
        'name': 'other/app',
        'branch': 'feature',
        'linuxWorkflows': null,
        'macosWorkflows': ['genuineci/../bad.dart'],
      }.entries) {
        final before = repo[field.key];
        repo[field.key] = field.value;
        await expectLater(apply(), invalid, reason: field.key);
        repo[field.key] = before;
      }
      expect(await state(), [false, false, [], []]);
    },
  );

  test(
    'a missing or stale second repository prevents partial activation',
    () async {
      await addWeb();
      await authorize();
      await expectLater(apply(), invalid);
      final second = {...repo, 'repositoryId': 20};
      review['repositories'] = [repo, second];
      await expectLater(apply(), invalid);
      expect(await state(), [false, false, [], []]);
      second['name'] = 'org/web';
      await apply();
      final result = await db.execute(
        r'select 1 from public.github_repositories where team_id=$1 and linux_ci',
        parameters: [team],
      );
      expect(result, hasLength(2));
    },
  );

  test('paused requires explicit empty grants and a boolean flag', () async {
    await authorize();
    for (final flag in [true, 'true', null]) {
      repo['paused'] = flag;
      await expectLater(apply(), invalid);
    }
    repo['linuxWorkflows'] = [];
    repo['macosWorkflows'] = [];
    repo.remove('paused');
    await expectLater(apply(), invalid);
    repo['paused'] = false;
    await expectLater(apply(), invalid);
    repo['paused'] = true;
    repo.remove('macosWorkflows');
    await expectLater(apply(), invalid);
    expect(await state(), [false, false, [], []]);
  });

  test(
    'paused repositories stay authorized without CI until rollback',
    () async {
      await authorize();
      await addWeb();
      final web = {
        ...repo,
        'repositoryId': 20,
        'name': 'org/web',
        'paused': true,
        'linuxWorkflows': [],
        'macosWorkflows': [],
      };
      review['repositories'] = [repo, web];
      await expectLater(apply(), invalid);
      expect(await state(), [false, false, [], []]);
      await authorize();
      await cutover(db, review, Cutover.activate);
      expect(await state(), [false, false, [], []]);
      await apply();
      expect((await state()).first, true);
      expect(await state(20), [false, false, [], []]);
      await db.execute(
        r'''update public.github_repositories set linux_ci=true
          where team_id=$1 and repository_id=20''',
        parameters: [team],
      );
      await expectLater(apply(Cutover.rollback), invalid);
      expect((await state()).first, true);
      await db.execute(
        r'''update public.github_repositories set linux_ci=false
          where team_id=$1 and repository_id=20''',
        parameters: [team],
      );
      await apply(Cutover.rollback);
      expect(await state(), [false, true, [], []]);
      expect(await state(20), [false, true, [], []]);
    },
  );

  test(
    'drains builds, exhausted event retries and pending Checks without replay',
    () async {
      await authorize();
      final job = (await db.execute(
        r'insert into public.build_jobs(team_id) values($1) returning id',
        parameters: [team],
      )).single.single;
      await expectLater(apply(), invalid);
      await db.execute(
        r"update public.build_jobs set status='succeeded',finished_at=now() where id=$1",
        parameters: [job],
      );
      await db.execute(
        r'''insert into private.build_requests(job_id,team_id,message_id,commands)
        values($1,$2,-txid_current(),'[]')''',
        parameters: [job, team],
      );
      addTearDown(() async {
        await db.execute(
          r'delete from private.build_requests where team_id=$1',
          parameters: [team],
        );
      });
      await expectLater(apply(), invalid);
      await db.execute(
        r'delete from private.build_requests where team_id=$1',
        parameters: [team],
      );
      await db.execute(
        r'insert into private.github_deliveries(delivery_id) values($1)',
        parameters: [team],
      );
      await db.execute(
        r'''
      insert into private.github_events
        (delivery_id,team_id,host,app_id,installation_id,repository_id,full_name,source,attempts)
        values($1,$2,$3,10,11,12,'org/app','{}',8)''',
        parameters: [team, team, host],
      );
      await expectLater(apply(), invalid);
      await db.execute(
        r'update private.github_events set due=null where team_id=$1',
        parameters: [team],
      );
      await apply();
      await db.execute(
        r'''
      insert into private.github_builds(job_id,delivery_id,workflow_path,checkout_sha)
      values($1,$2,'genuineci/ci.dart',repeat('a',40))''',
        parameters: [job, team],
      );
      await expectLater(apply(Cutover.rollback), invalid);
      await db.execute(
        r'update private.github_builds set due=null where job_id=$1',
        parameters: [job],
      );
      await apply(Cutover.rollback);
      expect(
        (await db.execute(
          r'select due from private.github_events where team_id=$1',
          parameters: [team],
        )).single.single,
        isNull,
      );
    },
  );
}
