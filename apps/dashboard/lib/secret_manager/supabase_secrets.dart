import 'package:supabase_flutter/supabase_flutter.dart';

typedef TeamSecret = ({String id, String name, DateTime updatedAt});

class SupabaseSecrets {
  SupabaseSecrets(this._client, this._teamId)
    : _userId = _client.auth.currentUser?.id;

  final SupabaseClient _client;
  final String _teamId;
  final String? _userId;

  void _checkSession() {
    if (_userId == null || _client.auth.currentUser?.id != _userId) {
      throw AuthSessionMissingException();
    }
  }

  Future<List<TeamSecret>> list() async {
    final secrets = <TeamSecret>[];
    while (true) {
      _checkSession();
      final result = await _client
          .from('team_secrets')
          .select('id,team_id,name,created_at,updated_at')
          .eq('team_id', _teamId)
          .order('updated_at', ascending: false)
          .order('id')
          .range(secrets.length, secrets.length + 99)
          .count();
      _checkSession();
      for (final row in result.data) {
        secrets.add((
          id: row['id'] as String,
          name: row['name'] as String,
          updatedAt: DateTime.parse(row['updated_at'] as String).toLocal(),
        ));
      }
      if (result.data.isEmpty || secrets.length >= result.count) return secrets;
    }
  }

  Future<void> save(String? id, String name, String value) => _write({
    'action': id == null ? 'create' : 'update',
    'id': ?id,
    'name': name,
    if (value.isNotEmpty) 'value': value,
  });

  Future<void> delete(String id) => _write({'action': 'delete', 'id': id});

  Future<void> _write(Map<String, String> body) async {
    _checkSession();
    final result = await _client.functions.invoke(
      'team-secrets',
      body: {'team_id': _teamId, ...body},
    );
    _checkSession();
    if (result.status != 200 ||
        result.data is! Map ||
        result.data['id'] is! String) {
      throw const FormatException();
    }
  }
}
