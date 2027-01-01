import 'package:postgres/postgres.dart';
import 'package:supabase/supabase.dart';
import 'package:test/test.dart';

import 'local_supabase.dart';
import 'team_fixture.dart';

void main() {
  final fixture = TeamFixture();
  late Connection db;
  setUpAll(() async {
    await fixture.setUp();
    await fixture.connectRepository(fixture.aliceTeam);
    await fixture.connectRepository(fixture.sharedTeam);
    db = await Connection.openFromUrl(
      '${(await localConfig)['DB_URL']}?sslmode=disable',
    );
    addTearDown(db.close);
  });

  Future<bool> reserve(SupabaseClient client, String team, {int repo = 3}) =>
      client.rpc<bool>(
        'reserve_workflow_ai',
        params: {'p_team_id': team, 'p_repository_id': repo},
      );

  final denied = throwsA(
    isA<PostgrestException>().having((e) => e.code, 'SQLSTATE', '42501'),
  );

  test('quota requires membership and an active repository', () async {
    await expectLater(reserve(fixture.anon, fixture.aliceTeam), denied);
    await expectLater(reserve(fixture.bob, fixture.aliceTeam), denied);
    await expectLater(
      reserve(fixture.alice, fixture.aliceTeam, repo: 4),
      denied,
    );
    await expectLater(reserve(fixture.bob, fixture.bobTeam), denied);
    expect(await reserve(fixture.bob, fixture.sharedTeam), isTrue);
    await fixture.revokeBobMemberships();
    await expectLater(reserve(fixture.bob, fixture.sharedTeam), denied);
  });

  test('revoked and ambiguous connections are rejected', () async {
    final team = fixture.aliceTeam;
    await db.execute(
      r'''insert into public.github_repositories
        (team_id,host,app_id,repository_id,installation_id,owner_id,full_name,default_branch,needs_authorization)
        values ($1,$2,1,5,2,3,'org/app','main',true),
               ($1,$2,1,6,2,3,'org/app','main',false),
               ($1,$2,2,6,2,3,'org/app','main',false)''',
      parameters: [team, '$team.example.test'],
    );
    await expectLater(reserve(fixture.alice, team, repo: 5), denied);
    await expectLater(reserve(fixture.alice, team, repo: 6), denied);
  });

  test('concurrent requests share one daily allowance across teams', () async {
    final results = await Future.wait([
      for (var i = 0; i < 24; i++)
        reserve(
          fixture.alice,
          i.isEven ? fixture.aliceTeam : fixture.sharedTeam,
        ),
    ]);
    expect(results.where((allowed) => allowed), hasLength(20));
    expect(await reserve(fixture.alice, fixture.sharedTeam), isFalse);
    await db.execute(
      r'update private.workflow_ai_usage set usage_day = usage_day - 1 where user_id = $1',
      parameters: [fixture.aliceId],
    );
    expect(await reserve(fixture.alice, fixture.aliceTeam), isTrue);
  });
}
