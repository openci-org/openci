import 'package:supabase_flutter/supabase_flutter.dart';

Future<SupabaseClient?> initializeSupabase() async {
  final config = _readSupabaseConfig();
  if (config == null) return null;

  final supabase = await Supabase.initialize(
    url: config.url,
    publishableKey: config.publishableKey,
    authOptions: FlutterAuthClientOptions(
      detectSessionInUri: false,
      localStorage: SharedPreferencesLocalStorage(
        persistSessionKey: 'genuineci.auth.${config.url}',
      ),
    ),
  );
  return supabase.client;
}

({String url, String publishableKey})? _readSupabaseConfig() {
  const url = String.fromEnvironment('SUPABASE_URL');
  const key = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');
  if (url.isEmpty && key.isEmpty) return null;

  final uri = Uri.tryParse(url);
  const localHosts = {'localhost', '127.0.0.1', '::1', '10.0.2.2'};
  final localHttp = uri?.scheme == 'http' && localHosts.contains(uri?.host);
  if (uri == null ||
      uri.host.isEmpty ||
      (uri.scheme != 'https' && !localHttp) ||
      !key.startsWith('sb_publishable_')) {
    throw StateError('Check SUPABASE_URL and SUPABASE_PUBLISHABLE_KEY.');
  }
  return (url: url, publishableKey: key);
}
