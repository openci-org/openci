import 'package:http/http.dart' as http;

import '../auth/supabase_api.dart';
import '../credential_store/credential_config.dart';
import '../functions/function_response.dart';

typedef SecretResponse = FunctionResponse;

class SecretsApi extends SupabaseApi {
  SecretsApi(AuthProfile profile, {http.Client? client})
    : super(
        profile,
        client ?? http.Client(),
        timeout: const Duration(seconds: 65),
      );

  Future<SecretResponse> getSecrets(String teamId) =>
      _call({'action': 'list', 'teamId': teamId});
  Future<SecretResponse> saveSecret(
    String teamId,
    Map<String, dynamic> value,
  ) => _call({...value, 'action': 'save', 'teamId': teamId});
  Future<SecretResponse> deleteSecret(String teamId, String name) =>
      _call({'action': 'delete', 'teamId': teamId, 'name': name});
  Future<SecretResponse> generateCertificateKey(String teamId) =>
      _call({'action': 'generateCertificateKey', 'teamId': teamId});

  Future<SecretResponse> _call(Map<String, dynamic> data) async {
    final team = data['teamId'] as String;
    if (team != profile.teamId) return const SecretResponse(403, null);
    final action = data['action'];
    try {
      final input = <String, dynamic>{'team_id': team};
      if (action == 'generateCertificateKey') {
        input['action'] = action;
      } else {
        // Read only visible metadata. Resolve the exact name locally so user
        // input cannot change a PostgREST filter or target another key.
        final rows = await request(
          '/rest/v1/team_secrets',
          query: {
            'team_id': 'eq.$team',
            'select': 'id,name',
            'order': 'name.asc',
          },
        );
        if (rows is! List ||
            rows.any(
              (row) => row is! Map<String, dynamic> || row['name'] is! String,
            )) {
          throw const FormatException('Invalid secrets response');
        }
        final secrets = rows.cast<Map<String, dynamic>>();
        if (action == 'list') {
          return SecretResponse(200, {
            'success': true,
            'secrets': [
              for (final row in secrets) {'name': row['name'] as String},
            ],
          });
        }
        final name = data['name'] as String;
        final existing = secrets
            .where((row) => row['name'] == name)
            .singleOrNull;
        if (existing != null) input['id'] = existing['id'] as String;
        if (action == 'delete') {
          if (existing == null) return const SecretResponse(404, null);
          input['action'] = 'delete';
        } else if (action == 'save' &&
            data['value'] is String &&
            data['value'] != '') {
          input.addAll({
            'action': existing == null ? 'create' : 'update',
            'name': name,
            'value': data['value'],
          });
        } else {
          return const SecretResponse(400, null);
        }
      }
      final result = await request('/functions/v1/team-secrets', body: input);
      if (result case {
        'id': final String id,
      } when id.isNotEmpty && (input['id'] == null || input['id'] == id)) {
        return const SecretResponse(200, {'success': true});
      }
      throw const FormatException('Invalid secret response');
    } on SupabaseRequestException catch (error) {
      return SecretResponse(error.status, null);
    }
  }
}

Uri secretFunctionEndpoint(AuthProfile profile) =>
    supabaseUri(profile, '/functions/v1/team-secrets');
