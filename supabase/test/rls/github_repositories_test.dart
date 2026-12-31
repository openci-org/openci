import 'package:supabase/supabase.dart';
import 'package:test/test.dart';

import 'team_fixture.dart';

void main() {
  final fixture = TeamFixture();
  const table = 'github_repositories';
  final denied = throwsA(
    isA<PostgrestException>().having((e) => e.code, 'SQLSTATE', '42501'),
  );
  setUpAll(() async {
    await fixture.setUp();
    await fixture.connectRepository(fixture.aliceTeam);
  });

  test('Repository metadata is visible only to current team members', () async {
    await expectLater(fixture.anon.from(table).select(), denied);
    final team = fixture.aliceTeam;
    expect(
      await fixture.alice.from(table).select('full_name').eq('team_id', team),
      [
        {'full_name': 'org/app'},
      ],
    );
    expect(await fixture.bob.from(table).select().eq('team_id', team), isEmpty);
  });

  test(
    'Even a member cannot claim repositories or clear a revocation through the Data API',
    () async {
      final repositories = fixture.alice.from(table);
      await expectLater(
        repositories.insert({'team_id': fixture.aliceTeam}),
        denied,
      );
      await expectLater(
        repositories
            .update({'needs_authorization': false})
            .eq('team_id', fixture.aliceTeam),
        denied,
      );
      await expectLater(
        repositories.delete().eq('team_id', fixture.aliceTeam),
        denied,
      );
    },
  );
}
