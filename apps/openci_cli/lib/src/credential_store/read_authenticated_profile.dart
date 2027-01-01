import 'package:http/http.dart' as http;

import '../auth/supabase_api.dart';
import 'credential_config.dart';
import 'credential_store.dart';

Future<AuthProfile?> readAuthenticatedProfile(CredentialStore store) async {
  final config = await store.get();
  final profile = config.profiles[config.activeProfile];
  if (profile == null || !profile.isSupabase) return null;
  supabaseUri(profile, '/');

  final expiresAt = profile.expiresAt;
  if (profile.token.isNotEmpty &&
      expiresAt != null &&
      expiresAt.isAfter(
        DateTime.now().toUtc().add(const Duration(minutes: 1)),
      )) {
    return profile;
  }
  if (profile.refreshToken.isEmpty) throw const SupabaseRequestException(401);
  final client = http.Client();
  try {
    final updated = await SupabaseApi(profile, client).refresh();
    final latest = await store.get();
    if (latest.activeProfile != config.activeProfile ||
        latest.profiles[config.activeProfile] != profile) {
      throw const SupabaseRequestException(401);
    }
    await store.saveProfile(config.activeProfile, updated, setActive: false);
    return updated;
  } finally {
    client.close();
  }
}
