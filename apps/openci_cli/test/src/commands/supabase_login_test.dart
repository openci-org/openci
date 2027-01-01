import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:cli_util/cli_logging.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openci_cli_plus/openci_cli_plus.dart';
import 'package:openci_cli_plus/src/auth/cloud_profile.dart';
import 'package:openci_cli_plus/src/credential_store/read_authenticated_profile.dart';
import 'package:openci_cli_plus/src/mcp/build_api.dart';
import 'package:openci_cli_plus/src/mcp/find_jobs.dart';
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
            return (email: 'user@example.test', code: '001205');
          },
        ),
      );
    return runner.run(['login', ...args]);
  }

  for (final args in <List<String>>[
    [],
    ['--team-id', 'alice'],
  ]) {
    test('Cloud OTP selects a team and MCP uses that session: $args', () async {
      const selfHosted = AuthProfile(
        authType: 'supabase',
        serverUrl: 'https://ci.example.test',
        supabasePublishableKey: 'sb_publishable_example',
      );
      await store.saveProfile('supabase', selfHosted, setActive: false);
      final paths = <String>[];
      final client = MockClient((request) async {
        paths.add(request.url.path);
        expect(request.url.origin, 'https://countryroad.tail4beb18.ts.net');
        expect(request.headers['apikey'], cloudProfile.supabasePublishableKey);
        expect(
          request.headers['Authorization'],
          request.url.path.startsWith('/auth/')
              ? isNull
              : 'Bearer private-access',
        );
        switch (request.url.path) {
          case '/auth/v1/otp':
            return http.Response('{}', 200);
          case '/auth/v1/verify':
            return http.Response(jsonEncode(session), 200);
          case '/rest/v1/teams':
            return http.Response(
              jsonEncode([
                team,
                if (args.isNotEmpty) {...team, 'id': 'another'},
              ]),
              200,
            );
          case '/rest/v1/rpc/find_build_jobs':
            expect(jsonDecode(request.body)['p_team_id'], 'alice');
            return http.Response('[]', 200);
          default:
            throw StateError('Unexpected endpoint');
        }
      });
      expect(await login(client, args), 0);
      expect((await store.get()).activeProfile, 'cloud');
      expect(await store.getProfile('supabase'), selfHosted);
      final profile = (await readAuthenticatedProfile(store))!;
      expect(profile.isSupabase, isTrue);
      expect(profile.teamId, 'alice');
      expect(await store.getProfile('remote'), previous);
      final api = BuildApi(profile, client);
      expect(
        api.dashboardUrl('job'),
        'https://dashboard.openci.org/?build=job',
      );
      await findJobs(api, {'pr_url': 'https://github.com/org/app/pull/7'});
      expect(paths, [
        '/auth/v1/otp',
        '/auth/v1/verify',
        '/rest/v1/teams',
        '/rest/v1/rpc/find_build_jobs',
      ]);
    });
  }

  test('retired Cloud sessions prompt for OTP without refreshing', () async {
    for (final expiry in [DateTime.utc(2000), DateTime.utc(2999)]) {
      final old = previous.copyWith(
        serverUrl: 'https://old.example.test',
        refreshToken: 'private-refresh',
        teamId: 'legacy',
        expiresAt: expiry,
      );
      await store.saveProfile('remote', old);
      await http.runWithClient(() async {
        expect(await readAuthenticatedProfile(store), isNull);
        final runner = CommandRunner<int>('openci', 'test')
          ..addCommand(StatusCommand(logger: log, credentialStore: store));
        expect(await runner.run(['status']), 1);
        expect(log.messages.last, t.status.loginRequired);
        expect(await store.getActiveProfile(), old);
      }, () => MockClient((_) => fail('Unexpected request')));
    }
  });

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
        options.skip(2).toList(),
        ['--team-id', '  '],
        ['--server', 'https://example.com', '--firebase-api-key', 'ignored'],
      ]) {
        await expectLater(login(client, args), throwsA(isA<UsageException>()));
      }
      expect(await store.getActiveProfile(), previous);
    },
  );

  test('cancelled OTP login preserves the previous profile', () async {
    var requested = false;
    final runner = CommandRunner<int>('openci', 'test')
      ..addCommand(
        LoginCommand(
          credentialStore: store,
          logger: log,
          client: MockClient((_) async {
            requested = true;
            return http.Response('', 500);
          }),
          readOtp: (_) async => null,
        ),
      );
    expect(await runner.run(['login']), 1);
    expect(requested, isFalse);
    expect(await store.getActiveProfile(), previous);
  });

  test('OTP login leaves malformed credentials untouched', () async {
    final file = File(store.filePath);
    const malformed = '{"token":"private-old"';
    await file.writeAsString(malformed);
    final client = MockClient(
      (request) async => switch (request.url.path) {
        '/auth/v1/otp' => http.Response('{}', 200),
        '/auth/v1/verify' => http.Response(jsonEncode(session), 200),
        '/rest/v1/teams' => http.Response(jsonEncode([team]), 200),
        _ => throw StateError('Unexpected endpoint'),
      },
    );
    expect(await login(client), 1);
    expect(log.messages.last, t.login.saveFailed);
    expect(log.messages.join(), isNot(contains('private-')));
    expect(await file.readAsString(), malformed);
  });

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
