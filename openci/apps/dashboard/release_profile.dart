// Every field is embedded in public binaries. Change this profile in a reviewed
// release PR only after migrating accounts and validating the intended origin.
// Revert to DashboardReleaseProfile.firebase() to build the existing client.
const dashboardRelease = DashboardReleaseProfile.supabase(
  origin: 'https://countryroad.tail4beb18.ts.net',
  publishableKey:
      'sb_publishable_e6813b224d17a45d4cf5066b105b0a0cf07d3a0867ffa763',
  cloudBilling: true,
);

class DashboardReleaseProfile {
  const DashboardReleaseProfile.firebase()
    : origin = null,
      publishableKey = null,
      cloudBilling = false;

  const DashboardReleaseProfile.supabase({
    required String this.origin,
    required String this.publishableKey,
    this.cloudBilling = false,
  });

  final String? origin;
  final String? publishableKey;
  final bool cloudBilling;

  Map<String, String> get defines {
    final url = origin;
    if (url == null) return const {};
    final uri = Uri.tryParse(url);
    final key = publishableKey!;
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.origin != url ||
        !RegExp(r'^sb_publishable_[A-Za-z0-9_-]+$').hasMatch(key)) {
      throw StateError(
        'Expected a public HTTPS origin and Supabase publishable key.',
      );
    }
    return {
      'SUPABASE_URL': url,
      'SUPABASE_PUBLISHABLE_KEY': key,
      if (cloudBilling) 'GENUINECI_CLOUD_BILLING': 'true',
    };
  }
}
