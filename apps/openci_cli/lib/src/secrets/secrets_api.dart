import '../auth/supabase_api.dart';
import '../credential_store/credential_config.dart';
import '../functions/callable_api.dart';

typedef SecretResponse = FunctionResponse;

class SecretsApi extends CallableApi {
  SecretsApi(AuthProfile profile, {super.client})
    : super(profile, 'teamSecrets');

  @override
  Uri get endpoint => secretFunctionEndpoint(profile);

  Future<SecretResponse> getSecrets(String teamId) =>
      call({'action': 'list', 'teamId': teamId});
  Future<SecretResponse> saveSecret(
    String teamId,
    Map<String, dynamic> value,
  ) => call({'action': 'save', 'teamId': teamId, ...value});
  Future<SecretResponse> deleteSecret(String teamId, String name) =>
      call({'action': 'delete', 'teamId': teamId, 'name': name});
  Future<SecretResponse> generateCertificateKey(String teamId) =>
      call({'action': 'generateCertificateKey', 'teamId': teamId});

  @override
  Future<SecretResponse> call(Map<String, dynamic> data) async {
    if (!profile.isSupabase) return super.call(data);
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
        final rows =
            await supabase.request(
                  '/rest/v1/team_secrets',
                  query: {
                    'team_id': 'eq.$team',
                    'select': 'id,name',
                    'order': 'name.asc',
                  },
                )
                as List;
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
      final result = await supabase.request(
        '/functions/v1/team-secrets',
        body: input,
      );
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

Uri secretFunctionEndpoint(AuthProfile profile) => profile.isSupabase
    ? supabaseUri(profile, '/functions/v1/team-secrets')
    : firebaseFunctionEndpoint(profile, 'teamSecrets');
