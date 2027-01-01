import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openci_cli_plus/src/credential_store/credential_config.dart';
import 'package:openci_cli_plus/src/secrets/secrets_api.dart';
import 'package:test/test.dart';

void main() {
  const profile = AuthProfile(
    teamId: 'team',
    token: 'user-token',
    authType: 'supabase',
    serverUrl: 'https://ci.example.test',
    supabasePublishableKey: 'sb_publishable_test',
  );

  test(
    'Vault metadata and create, update and delete stay in the active team',
    () async {
      final writes = <Object?>[];
      final api = SecretsApi(
        profile,
        client: MockClient((request) async {
          expect(request.followRedirects, isFalse);
          expect(request.headers['authorization'], 'Bearer user-token');
          expect(request.headers['apikey'], 'sb_publishable_test');
          if (request.method == 'GET') {
            expect(request.url.path, '/rest/v1/team_secrets');
            expect(request.url.queryParameters['select'], 'id,name');
            expect(request.url.queryParameters['team_id'], 'eq.team');
            return http.Response(
              '[{"id":"existing","name":"TOKEN","value":"never"}]',
              200,
            );
          }
          expect(request.url.path, '/functions/v1/team-secrets');
          writes.add(jsonDecode(request.body));
          return http.Response('{"id":"existing"}', 200);
        }),
      );
      expect((await api.getSecrets('team')).body, {
        'success': true,
        'secrets': [
          {'name': 'TOKEN'},
        ],
      });
      expect(
        (await api.saveSecret('team', {
          'teamId': 'other',
          'action': 'delete',
          'name': 'NEW',
          'value': 'private',
        })).isSuccessful,
        isTrue,
      );
      expect(
        (await api.saveSecret('team', {
          'name': 'TOKEN',
          'value': 'other',
        })).isSuccessful,
        isTrue,
      );
      expect((await api.deleteSecret('team', 'TOKEN')).isSuccessful, isTrue);
      expect((await api.deleteSecret('team', 'MISSING')).statusCode, 404);
      expect((await api.deleteSecret('other', 'TOKEN')).statusCode, 403);
      expect(writes, [
        {
          'action': 'create',
          'team_id': 'team',
          'name': 'NEW',
          'value': 'private',
        },
        {
          'action': 'update',
          'team_id': 'team',
          'name': 'TOKEN',
          'value': 'other',
          'id': 'existing',
        },
        {'action': 'delete', 'team_id': 'team', 'id': 'existing'},
      ]);
    },
  );
}
