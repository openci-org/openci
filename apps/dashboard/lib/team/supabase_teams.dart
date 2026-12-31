import 'package:supabase_flutter/supabase_flutter.dart';

typedef SupabaseTeam = ({String id, String name});

Future<List<SupabaseTeam>> fetchSupabaseTeams(SupabaseClient client) async {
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
    if (page.data.isEmpty || page.data.length >= page.count) return teams;
  }
}
