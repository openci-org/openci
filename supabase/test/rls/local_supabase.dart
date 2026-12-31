import 'dart:convert';
import 'dart:io';

final localConfig = _loadConfig();

Future<Map<String, dynamic>> _loadConfig() async {
  final result = await Process.run('supabase', ['status', '-o', 'json']);
  if (result.exitCode != 0) {
    throw StateError('Run supabase start before running the tests.');
  }
  final config = jsonDecode(result.stdout as String) as Map<String, dynamic>;
  for (final key in ['API_URL', 'DB_URL']) {
    if (Uri.parse(config[key] as String).host != '127.0.0.1') {
      throw StateError('Tests require a local Supabase stack.');
    }
  }
  return config;
}
