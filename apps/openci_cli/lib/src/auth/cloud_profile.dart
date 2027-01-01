import '../credential_store/credential_config.dart';
import 'firebase_auth_client.dart';

// Public client settings from openci/apps/dashboard/release_profile.dart.
const cloudProfile = AuthProfile(
  authType: 'supabase',
  serverUrl: 'https://countryroad.tail4beb18.ts.net',
  supabasePublishableKey:
      'sb_publishable_e6813b224d17a45d4cf5066b105b0a0cf07d3a0867ffa763',
);

bool isCloudSupabase(AuthProfile profile) =>
    profile.isSupabase &&
    profile.serverUrl.replaceFirst(RegExp(r'/+$'), '') ==
        cloudProfile.serverUrl;

// A Firebase session cannot authenticate the same email address on Supabase.
// Never refresh or forward the old Cloud credentials.
bool isRetiredCloudProfile(AuthProfile profile) =>
    !profile.isSupabase &&
    profile.firebaseAuthEmulatorHost == null &&
    (profile.firebaseApiKey == legacyCloudApiKey ||
        profile.firebaseProjectId == 'openci-b1b91' ||
        (profile.firebaseApiKey.isEmpty &&
            Uri.tryParse(profile.serverUrl)?.host ==
                'openci-worker-01.tail4beb18.ts.net'));
