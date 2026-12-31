import 'package:supabase_flutter/supabase_flutter.dart';

typedef SupabaseTeam = ({String id, String name});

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
