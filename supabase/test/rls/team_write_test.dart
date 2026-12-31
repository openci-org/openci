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

  Future<String> createTeam(
    SupabaseClient client,
    String requestId, {
    String name = ' Mobile Lab ',
  }) => client.rpc<String>(
    'create_team',
    params: {'team_name': name, 'request_id': requestId},
  );

  Future<bool> deleteTeam(SupabaseClient client, String team) =>
      client.rpc<bool>('delete_team', params: {'p_team_id': team});

  test('Anonymous users cannot create or rename a team', () async {
    await expectLater(ensureTeam(fixture.anon), denied);
    await expectLater(createTeam(fixture.anon, TeamFixture.uuid.v4()), denied);
    await expectLater(
      fixture.anon
          .from('teams')
          .update({'name': 'Other'})
          .eq('id', fixture.aliceTeam),
      denied,
    );
  });

  test('Concurrent retries add just one team to the creator’s teams', () async {
    final client = await fixture.newUser();
    await ensureTeam(client);
    final requestId = TeamFixture.uuid.v4();
    final ids = await Future.wait([
      createTeam(client, requestId),
      createTeam(client, requestId),
    ]);
    for (final id in ids.toSet()) {
      fixture.deleteTeamOnTearDown(id);
    }
    expect(ids.first, ids.last);
    final teams = await client.from('teams').select('name');
    expect(
      teams.map((t) => t['name']),
      unorderedEquals(['Haru のチーム', 'Mobile Lab']),
    );
    expect(
      await fixture.bob.from('teams').select().eq('id', ids.first),
      isEmpty,
    );
    await client.from('teams').update({'name': 'Renamed'}).eq('id', ids.first);
    expect(await createTeam(client, requestId), ids.first);
    expect(
      await client.from('teams').select('name').eq('id', ids.first).single(),
      {'name': 'Renamed'},
    );
  });

  test(
    'Request IDs are scoped to the caller and cannot restore access',
    () async {
      final a = await fixture.newUser();
      final b = await fixture.newUser();
      final requestId = TeamFixture.uuid.v4();
      final first = await createTeam(a, requestId);
      fixture.deleteTeamOnTearDown(first);
      final other = await createTeam(b, requestId);
      fixture.deleteTeamOnTearDown(other);
      expect(first, isNot(other));
      expect(await b.from('team_members').select('team_id').single(), {
        'team_id': other,
      });
      await fixture.removeMemberships(a.auth.currentUser!.id);
      await expectLater(createTeam(a, requestId), denied);
      expect(await a.from('teams').select(), isEmpty);
    },
  );

  test('A blank team name leaves no membership', () async {
    final client = await fixture.newUser();
    await expectLater(
      createTeam(client, TeamFixture.uuid.v4(), name: ' 　'),
      throwsA(
        isA<PostgrestException>().having((e) => e.code, 'SQLSTATE', '23514'),
      ),
    );
    expect(await client.from('team_members').select(), isEmpty);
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

  test(
    'Only current members can delete a team, and only via the RPC',
    () async {
      final team = fixture.sharedTeam;
      await expectLater(deleteTeam(fixture.anon, team), denied);
      await expectLater(deleteTeam(fixture.bob, fixture.aliceTeam), denied);
      await expectLater(
        fixture.alice.from('teams').delete().eq('id', team),
        denied,
      );
      await fixture.revokeBobMemberships();
      await expectLater(deleteTeam(fixture.bob, team), denied);
      expect(await fixture.teamExists(team), isTrue);
    },
  );

  test(
    'Deletion removes the team and all its memberships, preserving other teams',
    () async {
      final team = await createTeam(fixture.alice, TeamFixture.uuid.v4());
      fixture.deleteTeamOnTearDown(team);
      await fixture.alice.rpc<void>(
        'add_team_member',
        params: {
          'p_team_id': team,
          'p_email': fixture.bob.auth.currentUser!.email,
        },
      );
      expect(await deleteTeam(fixture.bob, team), isTrue);
      expect(await fixture.teamExists(team), isFalse);
      for (final client in [fixture.alice, fixture.bob]) {
        expect(
          await client.from('team_members').select().eq('team_id', team),
          isEmpty,
        );
        expect(await client.from('teams').select('id'), hasLength(2));
      }
      await expectLater(deleteTeam(fixture.alice, team), denied);
    },
  );

  test(
    'The last team cannot be deleted, even with concurrent requests',
    () async {
      final client = await fixture.newUser();
      await ensureTeam(client);
      final first = client.auth.currentUser!.id;
      expect(await deleteTeam(client, first), isFalse);
      final second = await createTeam(client, TeamFixture.uuid.v4());
      fixture.deleteTeamOnTearDown(second);
      final results = await Future.wait([
        deleteTeam(client, first),
        deleteTeam(client, second),
      ]);
      expect(results, unorderedEquals([true, false]));
      final remaining = results.first ? second : first;
      expect(await client.from('teams').select('id').single(), {
        'id': remaining,
      });
      expect(await deleteTeam(client, remaining), isFalse);
    },
  );
}
