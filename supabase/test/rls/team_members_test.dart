import 'package:supabase/supabase.dart';
import 'package:test/test.dart';

import 'team_fixture.dart';

void main() {
  final fixture = TeamFixture();
  setUpAll(fixture.setUp);
  final denied = throwsA(
    isA<PostgrestException>().having((e) => e.code, 'SQLSTATE', '42501'),
  );
  Matcher failsWith(String reason) => throwsA(
    isA<PostgrestException>().having((e) => e.message, 'message', reason),
  );

  Future<List> members(SupabaseClient client, String team) =>
      client.rpc<List>('list_team_members', params: {'p_team_id': team});

  Future<void> add(SupabaseClient client, String team, String email) =>
      client.rpc<void>(
        'add_team_member',
        params: {'p_team_id': team, 'p_email': email},
      );

  Future<void> remove(SupabaseClient client, String team, String id) =>
      client.rpc<void>(
        'remove_team_member',
        params: {'p_team_id': team, 'p_user_id': id},
      );

  test(
    'Anonymous users and outsiders cannot list, look up or remove members',
    () async {
      final team = fixture.aliceTeam;
      for (final client in [fixture.anon, fixture.bob]) {
        await expectLater(members(client, team), denied);
        await expectLater(add(client, team, 'missing@example.test'), denied);
        await expectLater(remove(client, team, fixture.aliceId), denied);
      }
    },
  );

  test(
    'A member sees only the IDs and emails of this team, self first',
    () async {
      final alice = fixture.alice.auth.currentUser!;
      final bob = fixture.bob.auth.currentUser!;
      expect(await members(fixture.bob, fixture.sharedTeam), [
        {'user_id': bob.id, 'email': bob.email},
        {'user_id': alice.id, 'email': alice.email},
      ]);
      expect(await members(fixture.alice, fixture.aliceTeam), [
        {'user_id': alice.id, 'email': alice.email},
      ]);
    },
  );

  test('Adding a verified email grants access only until removal', () async {
    final guest = await fixture.newUser();
    final user = guest.auth.currentUser!;
    final team = fixture.aliceTeam;
    await add(fixture.alice, team, '  ${user.email!.toUpperCase()}  ');
    expect(await guest.from('teams').select('id'), [
      {'id': team},
    ]);
    expect(await members(guest, team), hasLength(2));
    await expectLater(
      add(guest, team, user.email!),
      failsWith('member_already_added'),
    );
    await expectLater(remove(guest, team, user.id), denied);
    await expectLater(
      guest
          .from('team_members')
          .delete()
          .eq('team_id', team)
          .eq('user_id', user.id),
      denied,
    );
    await remove(fixture.alice, team, user.id);
    expect(await guest.from('teams').select(), isEmpty);
    await expectLater(members(guest, team), denied);
    await expectLater(add(guest, team, user.email!), denied);
    await expectLater(remove(guest, team, fixture.aliceId), denied);
  });

  test(
    'Invalid, unknown, unverified and banned accounts are not added',
    () async {
      final unverified = await fixture.createAccount(verified: false);
      final banned = await fixture.createAccount(banned: true);
      final team = fixture.bobTeam;
      for (final (email, reason) in [
        ('not-an-email', 'invalid_email'),
        ('${TeamFixture.uuid.v4()}@example.test', 'member_not_registered'),
        (unverified.email!, 'member_email_not_verified'),
        (banned.email!, 'member_unavailable'),
      ]) {
        await expectLater(add(fixture.bob, team, email), failsWith(reason));
      }
      expect(await members(fixture.bob, team), hasLength(1));
    },
  );

  test('Only one of two concurrent mutual removals can succeed', () async {
    final first = await fixture.newUser();
    final second = await fixture.newUser();
    final team = first.auth.currentUser!.id;
    await first.rpc<void>('ensure_initial_team', params: {'team_name': 'Race'});
    await add(first, team, second.auth.currentUser!.email!);

    Future<String> attempt(SupabaseClient actor, SupabaseClient target) async {
      try {
        await remove(actor, team, target.auth.currentUser!.id);
        return 'removed';
      } on PostgrestException catch (error) {
        if (error.code != '42501') rethrow;
        return 'denied';
      }
    }

    final results = await Future.wait([
      attempt(first, second),
      attempt(second, first),
    ]);
    expect(results, unorderedEquals(['removed', 'denied']));
    final remaining = results.first == 'removed' ? first : second;
    expect(await members(remaining, team), hasLength(1));
  });
}
