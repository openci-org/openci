import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:cli_util/cli_logging.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openci_cli_plus/openci_cli_plus.dart';
import 'package:openci_cli_plus/src/credential_store/read_authenticated_profile.dart';
import 'package:test/test.dart';

class _Log extends StandardLogger {
  final messages = <String>[];

  @override
  void stdout(String message) => messages.add(message);

  @override
  void stderr(String message) => messages.add(message);
}

void main() {
  const options = [
    '--supabase-url',
    'https://ci.example.test/',
    '--supabase-publishable-key',
    'sb_publishable_example',
  ];
  const team = {
    'id': 'alice',
    'name': 'Alice',
    'createdAt': '2026-01-01T00:00:00Z',
    'updatedAt': '2026-01-01T00:00:00Z',
  };
  const session = {
    'access_token': 'private-access',
    'refresh_token': 'private-refresh',
    'expires_in': 3600,
  };
  const previous = AuthProfile(authType: 'firebase', token: 'legacy');
  late CredentialStore store;
  late _Log log;

  setUp(() async {
    final directory = await Directory.systemTemp.createTemp('supabase-cli-');
    addTearDown(() => directory.delete(recursive: true));
    store = CredentialStore(customFilePath: '${directory.path}/profile.json');
    await store.saveProfile('remote', previous);
    log = _Log();
  });

  Future<int?> login(http.Client client, [List<String> args = options]) {
    final runner = CommandRunner<int>('openci', 'test')
      ..addCommand(
        LoginCommand(
          credentialStore: store,
          client: client,
          logger: log,
          readOtp: (send) async {
            await send('user@example.test');
            return (email: 'user@example.test', password: '001205');
          },
        ),
      );
    return runner.run(['login', ...args]);
  }

  test(
    'OTP creates a first team and stores a separate refreshable profile',
    () async {
      var joined = false;
      final client = MockClient((request) async {
        expect(request.url.host, 'ci.example.test');
        expect(request.followRedirects, isFalse);
        expect(request.headers['apikey'], 'sb_publishable_example');
        if (request.url.path.startsWith('/auth/')) {
          expect(request.headers['Authorization'], isNull);
        } else {
          expect(request.headers['Authorization'], 'Bearer private-access');
        }
        switch (request.url.path) {
          case '/auth/v1/otp':
            expect(jsonDecode(request.body), {
              'email': 'user@example.test',
              'create_user': true,
            });
            return http.Response('{}', 200);
          case '/auth/v1/verify':
            expect(jsonDecode(request.body), {
              'email': 'user@example.test',
              'token': '001205',
              'type': 'email',
            });
            return http.Response(jsonEncode(session), 200);
          case '/rest/v1/teams':
            return http.Response(jsonEncode([if (joined) team]), 200);
          case '/rest/v1/rpc/ensure_initial_team':
            joined = true;
            return http.Response('', 204);
          default:
            throw StateError('Unexpected endpoint');
        }
      });
      expect(await login(client), 0);
      final profile = (await store.getActiveProfile())!;
      expect(profile.teamId, 'alice');
      expect(profile.isSupabase, isTrue);
      expect(await store.getProfile('remote'), previous);
      expect(log.messages.join(), isNot(contains('private-')));
      expect(log.messages.join(), isNot(contains('001205')));
      expect(profile.toString(), isNot(contains('private-')));
      await store.saveProfile(
        'supabase',
        profile.copyWith(expiresAt: DateTime.utc(2020)),
      );
      final refreshed = await http.runWithClient(
        () => readAuthenticatedProfile(store),
        () => MockClient((request) async {
          expect(request.url.path, '/auth/v1/token');
          expect(request.url.queryParameters, {'grant_type': 'refresh_token'});
          expect(jsonDecode(request.body), {
            'refresh_token': 'private-refresh',
          });
          expect(request.headers['Authorization'], isNull);
          return http.Response(
            jsonEncode({...session, 'refresh_token': 'rotated'}),
            200,
          );
        }),
      );
      expect(refreshed?.refreshToken, 'rotated');
      expect(await store.getActiveProfile(), refreshed);
    },
  );

  test(
    'rejects unsafe URL, mixed providers and server-side keys before login',
    () async {
      final client = MockClient((_) => fail('Unexpected request'));
      for (final args in [
        [...options, '--local'],
        [...options, '--firebase-api-key', 'bad'],
        ['--supabase-url', 'http://remote.example', ...options.skip(2)],
        [
          '--supabase-url',
          'https://someone@remote.example',
          ...options.skip(2),
        ],
        [...options.take(3), 'sb_secret_admin'],
        options.take(2).toList(),
      ]) {
        await expectLater(login(client, args), throwsA(isA<UsageException>()));
      }
      expect(await store.getActiveProfile(), previous);
    },
  );

  test('failed verification does not leak input or change profiles', () async {
    final client = MockClient(
      (request) async => request.url.path.endsWith('/otp')
          ? http.Response('{}', 200)
          : http.Response('invalid ${request.body}', 403),
    );
    expect(await login(client), 1);
    expect(await store.getActiveProfile(), previous);
    expect(log.messages.join(), isNot(contains('001205')));
  });
}
