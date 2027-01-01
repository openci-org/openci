import '../credential_store/credential_config.dart';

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
