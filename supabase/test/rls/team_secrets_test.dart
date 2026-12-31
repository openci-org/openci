import 'package:supabase/supabase.dart';
import 'package:test/test.dart';

import 'team_fixture.dart';

void main() {
  final fixture = TeamFixture();
  const table = 'team_secrets';
  final denied = throwsA(
    isA<PostgrestException>().having((e) => e.code, 'SQLSTATE', '42501'),
  );
  late String shared;
  late String personal;

  setUpAll(() async {
    await fixture.setUp();
    shared = await fixture.createSecret(fixture.sharedTeam, 'SHARED_TOKEN');
    personal = await fixture.createSecret(fixture.aliceTeam, 'PERSONAL_TOKEN');
  });

  test('Only current members see metadata and it contains no value', () async {
    await expectLater(fixture.anon.from(table).select(), denied);
    final rows = fixture.bob.from(table);
    expect(await rows.select().eq('id', personal), isEmpty);
    expect(await rows.select().eq('id', shared).single(), {
      'id': shared,
      'team_id': fixture.sharedTeam,
      'name': 'SHARED_TOKEN',
      'created_at': isA<String>(),
      'updated_at': isA<String>(),
    });
    await fixture.revokeBobMemberships();
    expect(await rows.select().eq('id', shared), isEmpty);
  });

  test('Members cannot directly insert, rename, or delete metadata', () async {
    final rows = fixture.alice.from(table);
    await expectLater(
      rows.insert({'team_id': fixture.aliceTeam, 'name': 'NEW_KEY'}),
      denied,
    );
    await expectLater(rows.update({'name': 'KEY'}).eq('id', personal), denied);
    await expectLater(rows.delete().eq('id', personal), denied);
  });

  test('Vault is inaccessible through the Data API', () async {
    for (final client in [fixture.anon, fixture.alice]) {
      await expectLater(
        client.schema('vault').from('decrypted_secrets').select('id').limit(0),
        throwsA(
          isA<PostgrestException>().having(
            (e) => e.code,
            'schema hidden or permission denied',
            anyOf('PGRST106', '42501'),
          ),
        ),
      );
    }
  });

  test('Secret writes and build reads require separate roles', () async {
    const writer = 'genuineci_secret_writer';
    const worker = 'genuineci_build_worker';
    for (final role in ['anon', 'authenticated', writer, worker]) {
      expect(await fixture.secretPrivileges(role), {
        'manage': role == writer,
        'resolve': role == worker,
        'read_mapping': false,
        'read_lease_owner': false,
        'read_vault': false,
      }, reason: role);
    }
  });

  test('Deleting a team removes its metadata and Vault entries', () async {
    final team = await fixture.alice.rpc<String>(
      'create_team',
      params: {'team_name': 'Disposable', 'request_id': TeamFixture.uuid.v4()},
    );
    fixture.deleteTeamOnTearDown(team);
    final secret = await fixture.createSecret(team, 'TOKEN');
    final vaultId = await fixture.vaultId(secret);
    expect(await fixture.vaultSecretExists(vaultId), isTrue);
    expect(
      await fixture.alice.rpc<bool>('delete_team', params: {'p_team_id': team}),
      isTrue,
    );
    expect(await fixture.alice.from(table).select().eq('id', secret), isEmpty);
    expect(await fixture.vaultSecretExists(vaultId), isFalse);
  });
}
