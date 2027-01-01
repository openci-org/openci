# Dashboard release cutover

Public builds use Supabase Auth and Cloud billing. Firebase Hosting serves the
Web Dashboard. The [self-hosted web build](../../supabase/runtime/README.md)
has its own release process. To change the public gateway, update `dashboardRelease`
in [release_profile.dart](../../openci/apps/dashboard/release_profile.dart) in a
reviewed PR after migrating accounts and checking team memberships.

```dart
const dashboardRelease = DashboardReleaseProfile.supabase(
  origin: 'https://ci.example.org',
  publishableKey: 'sb_publishable_example',
);
```

Use the external HTTPS origin of the Supabase gateway with no trailing slash.
These values go into the Web, Android, macOS, iOS archive, TestFlight and Android
startup test binaries. Keep all private keys and service credentials out of the
profile. Set `cloudBilling: true` only after configuring
[Cloud billing](../../supabase/functions/BILLING.md) and its Web return origin.

If Web and Kong have separate origins, set `DASHBOARD_ORIGIN` to Kong and
`DASHBOARD_WEB_ORIGIN` to the public Web origin. Keep GitHub's OAuth callback
on Kong at `/functions/v1/github-app/callback`. The browser must return to
`/github-auth.html` on the same origin that initiated sign-in. Firebase
Hosting with `cleanUrls` redirects this path to `/github-auth`. Serve the
callback page before the SPA rewrite. Use the Web origin for
`BILLING_DASHBOARD_ORIGIN` as well. A preview on another domain cannot complete
the public Web app's GitHub flow. Use a staging backend with its own Web return
origin to test the full flow before release.

Before merging, verify email OTP, team access, the GitHub App return URL and
live build links against the intended deployment. The startup test stops before
requesting an email. Preview builds share the selected backend. Merging to
`develop` publishes Web through Firebase Hosting. TestFlight runs separately on
release. Custom defines use a full Flutter build for the unsigned iOS archive.

### Local development

Set both `SUPABASE_URL` and `SUPABASE_PUBLISHABLE_KEY` in an untracked
`.env.local` before using the VS Code launch profile or running
`flutter run --dart-define-from-file=.env.local`. Use the local gateway origin
and publishable key for development. The Dashboard stops at startup if either
setting is missing. For self-hosted builds also set `OPENCI_SELF_HOSTED=true`.

### Native distribution

Increment the Dashboard version before a new Shorebird release. The iOS
TestFlight workflow takes its build number from the release job. For local
Android and Mac builds, start in `apps/dashboard` and regenerate the public
profile from the release commit before invoking Flutter.

```sh
dart tool/prepare_release.dart
flutter build apk --release --build-number="$ANDROID_VERSION_CODE" --dart-define-from-file=build/dashboard-defines.json
flutter build macos --release --config-only --build-number="$MAC_BUILD_NUMBER" --dart-define-from-file=build/dashboard-defines.json
```

Use a new build number for each platform. Configure `android/key.properties`
with the release keystore first and check the APK signer before distribution.
The Android PR job signs with a public test key. For a Mac release, archive
the Runner scheme in `macos/Runner.xcworkspace` and distribute through
App Store Connect in Xcode Organizer. The macOS PR archive is unsigned.
After upgrading from Firebase, sign in again using the email OTP.

For rollback, rebuild a known-good Supabase revision with the reviewed
profile. Older Firebase clients need to be updated before they can sign in.
