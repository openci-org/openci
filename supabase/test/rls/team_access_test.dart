import 'package:supabase/supabase.dart';
import 'package:test/test.dart';

import 'team_fixture.dart';

void main() {
  final fixture = TeamFixture();
  final denied = throwsA(
    isA<PostgrestException>().having((e) => e.code, 'SQLSTATE', '42501'),
  );

  setUpAll(fixture.setUp);

  test('Anonymous users cannot read teams', () async {
    await expectLater(fixture.anon.from('teams').select(), denied);
  });

  test('Anonymous users cannot read memberships', () async {
    await expectLater(fixture.anon.from('team_members').select(), denied);
  });

  test('Alice sees only her teams', () async {
    final teams = await fixture.alice.from('teams').select('name');
    expect(
      teams.map((team) => team['name']),
      unorderedEquals(['Alice', 'Shared']),
    );
  });

  test("Alice cannot look up Bob's private team by ID", () async {
    final teams = await fixture.alice
        .from('teams')
        .select()
        .eq('id', fixture.bobTeam);
    expect(teams, isEmpty);
  });

  test('Alice sees only her memberships, even in the shared team', () async {
    final rows = await fixture.alice
        .from('team_members')
        .select('team_id, user_id');
    expect(
      rows,
      unorderedEquals([
        {'team_id': fixture.aliceTeam, 'user_id': fixture.aliceId},
        {'team_id': fixture.sharedTeam, 'user_id': fixture.aliceId},
      ]),
    );
  });

  test('Alice cannot create a team directly', () async {
    await expectLater(
      fixture.alice.from('teams').insert({
        'id': fixture.temporaryTeamId(),
        'name': 'Forbidden',
      }),
      denied,
    );
  });

  test("Alice cannot join Bob's team directly", () async {
    await expectLater(
      fixture.alice.from('team_members').insert({
        'team_id': fixture.bobTeam,
        'user_id': fixture.aliceId,
      }),
      denied,
    );
  });

  test('Bob sees only his teams', () async {
    final teams = await fixture.bob.from('teams').select('name');
    expect(
      teams.map((team) => team['name']),
      unorderedEquals(['Bob', 'Shared']),
    );
  });

  test('Bob loses team access immediately after removal', () async {
    await fixture.revokeBobMemberships();
    expect(await fixture.bob.from('teams').select(), isEmpty);
  });

  test('Bob sees no memberships after removal', () async {
    await fixture.revokeBobMemberships();
    expect(await fixture.bob.from('team_members').select(), isEmpty);
  });
}
