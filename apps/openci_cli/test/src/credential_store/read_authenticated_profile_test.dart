import 'dart:convert';
import 'dart:io';

import 'package:openci_cli_plus/src/auth/supabase_api.dart';
import 'package:openci_cli_plus/src/credential_store/credential_config.dart';
import 'package:openci_cli_plus/src/credential_store/credential_store.dart';
import 'package:openci_cli_plus/src/credential_store/read_authenticated_profile.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

void main() {
  late Directory temp;
  late CredentialStore store;
  late AuthProfile profile;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('openci-refresh-test-');
    store = CredentialStore(customFilePath: '${temp.path}/credentials.json');
    profile = AuthProfile(
      serverUrl: 'https://ci.example.com',
      teamId: 'team-1',
      authType: 'supabase',
      token: 'old-id-token',
      refreshToken: 'old-refresh-token',
      supabasePublishableKey: 'sb_publishable_test',
      expiresAt: DateTime.now().toUtc().subtract(const Duration(minutes: 1)),
    );
    await store.saveProfile('local', const AuthProfile(token: 'local-api-key'));
    await store.saveProfile('remote', profile);
  });

  tearDown(() => temp.delete(recursive: true));

  Future<AuthProfile?> readWith(MockClientHandler handler) =>
      http.runWithClient(
        () => readAuthenticatedProfile(store),
        () => MockClient(handler),
      );

  for (final server in ['https://ci.example.com', 'http://localhost:8080']) {
    test('refreshes and persists rotated credentials for $server', () async {
      profile = profile.copyWith(serverUrl: server);
      await store.saveProfile('remote', profile);
      final updated = await readWith((request) async {
        expect(
          request.url,
          Uri.parse('$server/auth/v1/token?grant_type=refresh_token'),
        );
        expect(jsonDecode(request.body), {
          'refresh_token': 'old-refresh-token',
        });
        expect(request.headers['apikey'], 'sb_publishable_test');
        expect(request.followRedirects, isFalse);
        return http.Response(
          jsonEncode({
            'access_token': 'new-id-token',
            'refresh_token': 'new-refresh-token',
            'expires_in': 3600,
          }),
          200,
        );
      });

      expect(updated!.token, 'new-id-token');
      expect(updated.refreshToken, 'new-refresh-token');
      expect(updated.serverUrl, profile.serverUrl);
      expect(updated.teamId, 'team-1');
      expect(updated.supabasePublishableKey, 'sb_publishable_test');
      expect(updated.expiresAt!.isAfter(DateTime.now().toUtc()), isTrue);
      final saved = await store.get();
      expect(saved.activeProfile, 'remote');
      expect(saved.profiles['remote'], updated);
      expect(saved.profiles['local']!.token, 'local-api-key');
    });
  }

  test(
    'keeps an unexpired Supabase session without a network request',
    () async {
      profile = profile.copyWith(
        expiresAt: DateTime.now().toUtc().add(const Duration(minutes: 10)),
      );
      await store.saveProfile('remote', profile);
      final before = await File(store.filePath).readAsBytes();

      expect(
        await readWith((_) async => throw StateError('Unexpected request')),
        profile,
      );
      expect(await File(store.filePath).readAsBytes(), before);
    },
  );

  test('rejects local API key profiles without a network request', () async {
    const local = AuthProfile(token: 'local-api-key');
    await store.saveProfile('local', local);

    expect(
      await readWith((_) async => throw StateError('Unexpected request')),
      isNull,
    );
  });

  test(
    'preserves credentials when Supabase rejects the refresh token',
    () async {
      final before = await File(store.filePath).readAsBytes();

      await expectLater(
        readWith(
          (_) async => http.Response('{"error":"INVALID_REFRESH_TOKEN"}', 400),
        ),
        throwsA(isA<SupabaseRequestException>()),
      );
      expect(await File(store.filePath).readAsBytes(), before);
    },
  );

  test('does not overwrite a profile changed during refresh', () async {
    final changed = profile.copyWith(teamId: 'another-team');
    await expectLater(
      readWith((_) async {
        await store.saveProfile('remote', changed);
        return http.Response(
          jsonEncode({
            'access_token': 'new',
            'refresh_token': 'rotated',
            'expires_in': 3600,
          }),
          200,
        );
      }),
      throwsA(isA<SupabaseRequestException>()),
    );
    expect(await store.getActiveProfile(), changed);
  });
  test('rejects an invalid saved URL without changing credentials', () async {
    await store.saveProfile(
      'local',
      profile.copyWith(serverUrl: 'http://other.example.com'),
    );
    final before = await File(store.filePath).readAsBytes();
    var requests = 0;

    await expectLater(
      readWith((_) async {
        requests++;
        throw StateError('Unexpected request');
      }),
      throwsA(isA<FormatException>()),
    );
    expect(requests, 0);
    expect(await File(store.filePath).readAsBytes(), before);
  });

  test('rejects expired profiles without a refresh token', () async {
    await store.saveProfile('remote', profile.copyWith(refreshToken: ''));

    await expectLater(
      readWith((_) async => throw StateError('Unexpected request')),
      throwsA(isA<SupabaseRequestException>()),
    );
  });

  test('returns null when no active credentials exist', () async {
    await File(store.filePath).delete();
    expect(
      await readWith((_) async => throw StateError('Unexpected request')),
      isNull,
    );
  });
}
