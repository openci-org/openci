// Every field is embedded in public binaries. Change this profile in a reviewed
// release PR only after migrating accounts and validating the intended origin.
const dashboardRelease = DashboardReleaseProfile.supabase(
  origin: 'https://countryroad.tail4beb18.ts.net',
  publishableKey:
      'sb_publishable_e6813b224d17a45d4cf5066b105b0a0cf07d3a0867ffa763',
  cloudBilling: true,
);

class DashboardReleaseProfile {
  const DashboardReleaseProfile.supabase({
    required this.origin,
    required this.publishableKey,
    this.cloudBilling = false,
  });

  final String origin;
  final String publishableKey;
  final bool cloudBilling;

  Map<String, String> get defines {
    final uri = Uri.tryParse(origin);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.origin != origin ||
        !RegExp(r'^sb_publishable_[A-Za-z0-9_-]+$').hasMatch(publishableKey)) {
      throw StateError(
        'Expected a public HTTPS origin and Supabase publishable key.',
      );
    }
    return {
      'SUPABASE_URL': origin,
      'SUPABASE_PUBLISHABLE_KEY': publishableKey,
      if (cloudBilling) 'GENUINECI_CLOUD_BILLING': 'true',
    };
  }
}
