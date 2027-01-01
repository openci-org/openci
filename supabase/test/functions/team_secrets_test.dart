import 'package:supabase/supabase.dart';
import 'package:test/test.dart';

import '../rls/team_fixture.dart';

void main() {
  final fixture = TeamFixture();
  setUpAll(fixture.setUp);

  Future<String> write(
    SupabaseClient client,
    String team,
    String action, {
    String? id,
    String? name,
    String? value,
  }) async {
    final response = await client.functions.invoke(
      'team-secrets',
      body: {
        'action': action,
        'team_id': team,
        'id': ?id,
        'name': ?name,
        'value': ?value,
      },
    );
    expect(response.status, 200);
    expect(response.data, {'id': id ?? isA<String>()});
    return response.data['id'] as String;
  }

  Matcher rejected(int status, String error) => throwsA(
    isA<FunctionException>().having((e) => e.status, 'status', status).having(
      (e) => e.details,
      'error response',
      {'error': error},
    ),
  );

  test(
    'Certificate setup is create-only and never returns key material',
    () async {
      final team = fixture.aliceTeam;
      const action = 'generateCertificateKey';
      const name = 'OPENCI_GENERATED_IOS_CERTIFICATE_PRIVATE_KEY';
      await expectLater(
        write(fixture.alice, team, action, value: 'injected'),
        rejected(400, 'invalid_request'),
      );
      await expectLater(
        write(fixture.bob, team, action),
        rejected(403, 'forbidden'),
      );
      final id = await write(fixture.alice, team, action);
      try {
        final row = await fixture.alice
            .from('team_secrets')
            .select('name')
            .eq('id', id)
            .single();
        expect(row['name'], name);
        await expectLater(
          write(fixture.alice, team, action),
          rejected(409, 'duplicate_name'),
        );
      } finally {
        await write(fixture.alice, team, 'delete', id: id);
      }
    },
  );

  test(
    'Members can create, rename, replace and delete without reading a value',
    () async {
      final team = fixture.sharedTeam;
      final id = await write(
        fixture.alice,
        team,
        'create',
        name: 'DEPLOY_TOKEN',
        value: 'test-only',
      );
      final rows = fixture.alice.from('team_secrets');
      await expectLater(
        write(fixture.alice, team, 'read', id: id),
        rejected(400, 'invalid_request'),
      );
      await write(fixture.alice, team, 'update', id: id, name: '_deploy.v-2');
      expect(await fixture.secretMatches(id, 'test-only'), isTrue);
      await write(
        fixture.bob,
        team,
        'update',
        id: id,
        name: 'NEW_TOKEN',
        value: '',
      );
      expect((await rows.select().eq('id', id).single())['name'], 'NEW_TOKEN');
      expect(await fixture.secretMatches(id, 'test-only'), isTrue);
      const replacement = '  日本語\nsecond line\n';
      await write(
        fixture.alice,
        team,
        'update',
        id: id,
        name: 'NEW_TOKEN',
        value: replacement,
      );
      expect(await fixture.secretMatches(id, replacement), isTrue);
      final vaultId = await fixture.vaultId(id);
      await write(fixture.bob, team, 'delete', id: id);
      expect(await rows.select().eq('id', id), isEmpty);
      expect(await fixture.vaultSecretExists(vaultId), isFalse);
    },
  );

  test('Names are unique within each team, including after a rename', () async {
    final team = fixture.aliceTeam;
    Future<String> create(String team, String name) =>
        write(fixture.alice, team, 'create', name: name, value: 'test-only');
    final duplicate = rejected(409, 'duplicate_name');
    await create(team, 'API_KEY');
    await expectLater(create(team, 'API_KEY'), duplicate);
    await create(fixture.sharedTeam, 'API_KEY');
    final other = await create(team, 'OTHER_KEY');
    await expectLater(
      write(fixture.alice, team, 'update', id: other, name: 'API_KEY'),
      duplicate,
    );
  });

  test(
    'Anonymous, unrelated and former members cannot write secrets',
    () async {
      final team = fixture.sharedTeam;
      Future<String> create(SupabaseClient client, String team) =>
          write(client, team, 'create', name: 'TEAM_ONLY', value: 'test-only');
      final forbidden = rejected(403, 'forbidden');
      await expectLater(
        create(fixture.anon, team),
        rejected(401, 'unauthenticated'),
      );
      await expectLater(create(fixture.bob, fixture.aliceTeam), forbidden);
      final id = await create(fixture.alice, team);
      // Both teams are accessible to Alice, but the secret belongs to only one.
      await expectLater(
        write(fixture.alice, fixture.aliceTeam, 'delete', id: id),
        forbidden,
      );
      await fixture.revokeBobMemberships();
      await expectLater(
        write(
          fixture.bob,
          team,
          'update',
          id: id,
          name: 'STOLEN',
          value: 'new',
        ),
        forbidden,
      );
      await expectLater(write(fixture.bob, team, 'delete', id: id), forbidden);
      await write(fixture.alice, team, 'delete', id: id);
    },
  );

  test(
    'Team limits reject oversized writes without changing saved values',
    () async {
      final team = await fixture.alice.rpc<String>(
        'create_team',
        params: {'team_name': 'Limits', 'request_id': TeamFixture.uuid.v4()},
      );
      fixture.deleteTeamOnTearDown(team);
      Future<String> save(String name, String value, {String? id}) => write(
        fixture.alice,
        team,
        id == null ? 'create' : 'update',
        id: id,
        name: name,
        value: value,
      );
      final limit = rejected(409, 'team_limit');
      final large = 'é' * 32768;
      for (var i = 0; i < 3; i++) {
        await save('KEY_$i', large);
      }
      final fourth = await save('KEY_3', 'a' * 65535);
      final fifth = await save('KEY_4', 'x');
      await expectLater(save('KEY_4', 'xx', id: fifth), limit);
      expect(await fixture.secretMatches(fifth, 'x'), isTrue);
      await save('KEY_3', 'short', id: fourth);
      await save('KEY_4', 'xx', id: fifth);

      final lines = List.generate(1000, (i) => 'line$i').join('\n');
      await expectLater(save('MULTILINE', lines), limit);
      for (var i = 5; i < 64; i++) {
        await fixture.createSecret(team, 'KEY_$i');
      }
      await expectLater(save('EXTRA', 'test'), limit);
      await save('RENAMED', 'new', id: fifth);
      expect(await fixture.secretMatches(fifth, 'new'), isTrue);
    },
  );

  test('Invalid keys, reserved keys and invalid values are rejected', () async {
    Future<String> create(String name, String value) => write(
      fixture.alice,
      fixture.aliceTeam,
      'create',
      name: name,
      value: value,
    );
    for (final key in [
      '1NAME',
      'BAD=NAME',
      'PATH',
      'OPENCI_CONTEXT',
      'A' * 256,
    ]) {
      await expectLater(
        create(key, 'test-only'),
        rejected(400, 'invalid_name'),
      );
    }
    await expectLater(create('BLANK', ''), rejected(400, 'invalid_value'));
    final maxValue = 'é' * 32768;
    await expectLater(
      create('LARGE', '${maxValue}x'),
      rejected(400, 'invalid_value'),
    );
    await create('A' * 255, maxValue);
  });
}
