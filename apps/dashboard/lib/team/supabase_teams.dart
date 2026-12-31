import 'package:supabase_flutter/supabase_flutter.dart';

typedef SupabaseTeam = ({String id, String name});
typedef SupabaseTeamMember = ({String userId, String? email});

Future<List<SupabaseTeamMember>> fetchSupabaseTeamMembers(
  SupabaseClient client,
  String teamId,
) async {
  final userId = client.auth.currentUser?.id;
  if (userId == null) throw AuthSessionMissingException();
  final rows = await client.rpc<List>(
    'list_team_members',
    params: {'p_team_id': teamId},
  );
  if (client.auth.currentUser?.id != userId) {
    throw AuthSessionMissingException();
  }
  return [
    for (final row in rows)
      (userId: row['user_id'] as String, email: row['email'] as String?),
  ];
}

Future<void> addSupabaseTeamMember(
  SupabaseClient client,
  String teamId,
  String email,
) => client.rpc<void>(
  'add_team_member',
  params: {'p_team_id': teamId, 'p_email': email},
);

Future<void> removeSupabaseTeamMember(
  SupabaseClient client,
  String teamId,
  String userId,
) => client.rpc<void>(
  'remove_team_member',
  params: {'p_team_id': teamId, 'p_user_id': userId},
);

Future<List<SupabaseTeam>> fetchSupabaseTeams(
  SupabaseClient client, {
  String? initialTeamName,
}) async {
  final userId = client.auth.currentUser?.id;
  if (userId == null) throw AuthSessionMissingException();

  // RLS scopes the query. Keep GetMyTeams' ID order across PostgREST pages.
  final teams = <SupabaseTeam>[];
  while (true) {
    var query = client.from('teams').select('id,name');
    if (teams.isNotEmpty) query = query.gt('id', teams.last.id);
    final page = await query.order('id', ascending: true).count();
    if (client.auth.currentUser?.id != userId) {
      throw AuthSessionMissingException();
    }
    for (final row in page.data) {
      teams.add((id: row['id'] as String, name: row['name'] as String));
    }
    if (page.data.isEmpty || page.data.length >= page.count) break;
  }
  if (teams.isNotEmpty || initialTeamName == null) return teams;

  await client.rpc<void>(
    'ensure_initial_team',
    params: {'team_name': initialTeamName},
  );
  if (client.auth.currentUser?.id != userId) {
    throw AuthSessionMissingException();
  }
  // A concurrent login may have created the team with a different name.
  return fetchSupabaseTeams(client);
}

Future<String> createSupabaseTeam(
  SupabaseClient client,
  String requestId,
  String name,
) => client.rpc<String>(
  'create_team',
  params: {'team_name': name.trim(), 'request_id': requestId},
);

/// Returns false if this is now the caller's last team.
Future<bool> deleteSupabaseTeam(SupabaseClient client, String teamId) =>
    client.rpc<bool>('delete_team', params: {'p_team_id': teamId});

Future<bool> renameSupabaseTeam(
  SupabaseClient client,
  String teamId,
  String name,
) async {
  final updated = await client
      .from('teams')
      .update({'name': name.trim()})
      .eq('id', teamId)
      .select('id');
  // RLS filters out the update if membership was revoked during editing.
  return updated.isNotEmpty;
}
