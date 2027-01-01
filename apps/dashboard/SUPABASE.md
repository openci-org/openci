# Dashboard release cutover

The public builds use Firebase by default. The [self-hosted web build](../../supabase/runtime/README.md)
has its own release process. To switch public builds, change only `dashboardRelease`
in [release_profile.dart](../../openci/apps/dashboard/release_profile.dart) in a
reviewed PR after migrating accounts and checking team memberships.

```dart
const dashboardRelease = DashboardReleaseProfile.supabase(
  origin: 'https://ci.example.org',
  publishableKey: 'sb_publishable_example',
);
```

Use the external HTTPS origin of the Supabase gateway with no trailing slash.
These values go into the Web, Android, iOS archive, TestFlight and Android
startup test binaries. Keep all private keys and service credentials out of the
profile. Set `cloudBilling: true` only after configuring
[Cloud billing](../../supabase/functions/BILLING.md) and its Web return origin.

Before merging, verify email OTP, team access, the GitHub App return URL and
live build links against the intended deployment. The startup test stops before
requesting an email. Preview builds share the selected backend. Merging to
`develop` publishes Web through Firebase Hosting. TestFlight runs separately on
release. Custom defines use a full Flutter build for the unsigned iOS archive.

For rollback, restore `DashboardReleaseProfile.firebase()` and rebuild each
affected client. Installed apps keep their compiled configuration. Keep the
previous services and client build inputs available until older releases have
been retired. Both profiles still compile the Firebase code and require the
existing Firebase options and native configuration files.
