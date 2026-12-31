import 'package:supabase/supabase.dart';
import 'package:test/test.dart';

import 'team_fixture.dart';

void main() {
  final fixture = TeamFixture();
  final denied = throwsA(
    isA<PostgrestException>().having((e) => e.code, 'SQLSTATE', '42501'),
  );
  setUpAll(fixture.setUp);

  Future<void> ensureTeam(SupabaseClient client) =>
      client.rpc('ensure_initial_team', params: {'team_name': 'Haru のチーム'});

  test('Anonymous users cannot create or rename a team', () async {
    await expectLater(ensureTeam(fixture.anon), denied);
    await expectLater(
      fixture.anon
          .from('teams')
          .update({'name': 'Other'})
          .eq('id', fixture.aliceTeam),
      denied,
    );
  });

  test(
    'Concurrent setup creates one team and membership, retries preserve edits',
    () async {
      final client = await fixture.newUser();
      await Future.wait([ensureTeam(client), ensureTeam(client)]);
      final team = await client.from('teams').select().single();
      expect(team['name'], 'Haru のチーム');
      expect(
        await client.from('team_members').select('team_id,user_id').single(),
        {
          'team_id': team['id'],
          'user_id': client.auth.currentUser!.id,
        },
      );

      await client
          .from('teams')
          .update({'name': '  Mobile Lab  '})
          .eq('id', team['id']);
      await ensureTeam(client);
      final renamed = await client.from('teams').select().single();
      expect(renamed['name'], 'Mobile Lab');
      expect(renamed['updated_at'], isNot(team['updated_at']));
    },
  );

  test('Existing members do not get an additional team', () async {
    await ensureTeam(fixture.alice);
    expect(await fixture.alice.from('teams').select(), hasLength(2));
  });

  test('Repeating setup cannot restore revoked membership', () async {
    final client = await fixture.newUser();
    await ensureTeam(client);
    await fixture.removeMemberships(client.auth.currentUser!.id);
    await ensureTeam(client);
    expect(await client.from('teams').select(), isEmpty);
    expect(await client.from('team_members').select(), isEmpty);
  });

  test(
    'Members can rename a shared team but cannot update other columns',
    () async {
      final shared = fixture.sharedTeam;
      final teams = fixture.alice.from('teams');
      await teams.update({'name': 'New name'}).eq('id', shared);
      expect(
        await fixture.bob
            .from('teams')
            .select('name')
            .eq('id', shared)
            .single(),
        {'name': 'New name'},
      );
      await expectLater(
        teams.update({'id': fixture.temporaryTeamId()}).eq('id', shared),
        denied,
      );
      await expectLater(
        teams.update({'name': ' \t\n '}).eq('id', shared),
        throwsA(
          isA<PostgrestException>().having((e) => e.code, 'SQLSTATE', '23514'),
        ),
      );
    },
  );

  test('Non-members and former members cannot rename a team', () async {
    final teams = fixture.bob.from('teams');
    await fixture.revokeBobMemberships();
    for (final id in [fixture.aliceTeam, fixture.sharedTeam]) {
      expect(
        await teams.update({'name': 'Forbidden'}).eq('id', id).select(),
        isEmpty,
      );
    }
  });
}
