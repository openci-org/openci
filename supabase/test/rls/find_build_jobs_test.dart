import 'package:supabase/supabase.dart';
import 'package:test/test.dart';

import 'team_fixture.dart';

void main() {
  final fixture = TeamFixture();
  setUpAll(fixture.setUp);

  Future<List<Map<String, dynamic>>> find(
    SupabaseClient client,
    String team, {
    String host = 'github.com',
    String repository = 'Org/App',
    int? pull = 7,
    String? sha,
    int offset = 0,
  }) => client.rpc<List<Map<String, dynamic>>>(
    'find_build_jobs',
    params: {
      'p_team_id': team,
      'p_host': host,
      'p_repository': repository,
      'p_pull_number': pull,
      'p_commit_sha': sha,
      'p_offset': offset,
    },
  );

  test('Only active team members can find their GitHub jobs', () async {
    final team = fixture.sharedTeam;
    final shared = await fixture.createPreview(team, {});
    await fixture.createPreview(fixture.aliceTeam, {});
    await expectLater(
      find(fixture.anon, team),
      throwsA(
        isA<PostgrestException>().having((e) => e.code, 'SQLSTATE', '42501'),
      ),
    );
    expect(await find(fixture.bob, fixture.aliceTeam), isEmpty);
    final rows = await find(fixture.bob, team);
    expect(rows.single, {
      'job_id': shared,
      'workflow': 'openci/hosting.dart',
      'status': 'succeeded',
      'commit_sha': null,
      'latest_run_id': null,
    });
    await fixture.revokeBobMemberships();
    expect(await find(fixture.bob, team), isEmpty);
  });

  test(
    'Host, repository, PR, commit and pagination restrict results',
    () async {
      final team = fixture.aliceTeam;
      final alice = fixture.alice;
      final job = await fixture.createPreview(team, {}, pull: 42);
      expect((await find(alice, team, pull: 42)).single['job_id'], job);
      expect(
        await find(alice, team, pull: 42, host: 'gh.example.test'),
        isEmpty,
      );
      expect(
        await find(alice, team, pull: 42, repository: 'org/other'),
        isEmpty,
      );
      expect(await find(alice, team, pull: null), isEmpty);
      expect(await find(alice, team, pull: 42, sha: 'a' * 40), isEmpty);
      expect(await find(alice, team, pull: 42, offset: 1), isEmpty);
    },
  );
}
