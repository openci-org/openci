import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dashboard/github/github_app_api.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  late SupabaseClient client;
  final posts = <Map<String, dynamic>>[];
  final callback = kIsWeb
      ? Uri.base.resolve('/github-auth.html')
      : Uri.parse('genuineci://github-auth');
  setUp(() async {
    posts.clear();
    client = SupabaseClient(
      'https://host.example.test',
      'sb_publishable_test',
      authOptions: const AuthClientOptions(
        authFlowType: AuthFlowType.implicit,
        autoRefreshToken: false,
      ),
      httpClient: MockClient((request) async {
        http.Response reply(Object result) => http.Response(
          jsonEncode(result),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
        if (request.url.path == '/auth/v1/verify') {
          return reply({
            'access_token': 'session',
            'refresh_token': 'refresh',
            'token_type': 'bearer',
            'user': {'id': 'member'},
          });
        }
        expect(request.url.path, '/functions/v1/github-app');
        expect(request.headers['authorization'], 'Bearer session');
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        posts.add(body);
        if (body['action'] == 'confirm') {
          return reply({
            'repository': {
              'repositoryId': body['repositoryId'],
              'installationId': body['installationId'],
              'fullName': 'org/repo',
              'defaultBranch': 'main',
            },
          });
        }
        return reply({'reference': 'reference', 'repositories': []});
      }),
    );
    addTearDown(client.dispose);
    await client.auth.verifyOTP(
      email: 'haru@example.test',
      token: '012345',
      type: OtpType.email,
    );
  });

  test(
    'PKCE callback exchanges the code only for the initiating user and team',
    () async {
      late Uri start;
      final api = GitHubAppApi(
        client,
        'team',
        authorize: (url) async {
          start = url;
          return callback.replace(
            fragment: "state=${url.queryParameters['state']}&code=test",
          );
        },
      );
      final result = await api.authenticate(renewId: 7);
      expect(start.origin, 'https://host.example.test');
      expect(start.path, '/functions/v1/github-app/authorize');
      expect(
        start.queryParameters.keys,
        unorderedEquals(['state', 'code_challenge']),
      );
      expect(start.queryParameters['state'], startsWith(kIsWeb ? 'w-' : 'n-'));
      final verifier = posts.single['verifier'] as String;
      expect(
        start.queryParameters['code_challenge'],
        base64UrlEncode(
          sha256.convert(utf8.encode(verifier)).bytes,
        ).replaceAll('=', ''),
      );
      expect(posts.single, {
        'action': 'exchange',
        'teamId': 'team',
        'code': 'test',
        'renewId': 7,
        'verifier': verifier,
      });
      expect(result?.reference, 'reference');
    },
  );

  test('only first connection carries CI consent', () async {
    final api = GitHubAppApi(client, 'team');
    const repo = (
      repositoryId: 9,
      installationId: 8,
      name: 'org/repo',
      branch: 'main',
      host: null,
      needsAuthorization: false,
    );
    await api.confirm('first', repo, ciConsent: true);
    await api.confirm('renew', repo, ciConsent: false);
    expect(posts.first['ciConsent'], isTrue);
    expect(posts.first['repositoryId'], 9);
    expect(posts.last.containsKey('ciConsent'), isFalse);
  });

  if (kIsWeb) {
    GitHubAppApi returning(String target) => GitHubAppApi(
      client,
      'team',
      authorize: (url) async => Uri.base
          .resolve(target)
          .replace(
            fragment: "state=${url.queryParameters['state']}&code=test",
          ),
    );

    test('Firebase Hosting clean URL completes the Web exchange', () async {
      final result = await returning('/github-auth').authenticate();
      expect(result?.reference, 'reference');
      expect(posts.single['code'], 'test');
    });

    for (final target in [
      '/github-auth/',
      '/other/github-auth',
      '/github-auth.html.extra',
      'https://other.example.test/github-auth',
    ]) {
      test('Web rejects a matching state from $target', () async {
        await expectLater(
          returning(target).authenticate(),
          throwsFormatException,
        );
        expect(posts, isEmpty);
      });
    }
  }

  test(
    'an HTTPS callback on the API host cannot replace the Web or native return',
    () async {
      final api = GitHubAppApi(
        client,
        'team',
        authorize: (url) async => url
            .resolve('/github-auth.html')
            .replace(
              fragment: "state=${url.queryParameters['state']}&code=invalid",
            ),
      );
      await expectLater(api.authenticate(), throwsFormatException);
      expect(posts, isEmpty);
    },
  );

  test(
    'wrong state and a canceled callback never reach the exchange',
    () async {
      final bad = GitHubAppApi(
        client,
        'team',
        authorize: (_) async =>
            callback.replace(fragment: 'state=wrong&code=invalid'),
      );
      await expectLater(bad.authenticate(), throwsFormatException);
      final denied = GitHubAppApi(
        client,
        'team',
        authorize: (url) async => callback.replace(
          fragment: "state=${url.queryParameters['state']}&error=denied",
        ),
      );
      expect(await denied.authenticate(), isNull);
      expect(posts, isEmpty);
    },
  );
}
