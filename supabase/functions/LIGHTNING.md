# Lightning on self-hosted CI

This opt-in uses a private Supabase Storage bucket for Android release APKs,
apksim x64 debug APKs and unsigned iOS archive bases. The Firebase executor
keeps its existing R2 protocol and namespace. Start with an empty bucket. Never
copy bases between deployments or trust domains.

## Before enabling reuse

Finish the [Dashboard setup](../runtime/README.md) and verify
[ordinary mobile builds](GITHUB.md#dashboard-mobile-builds). Enable caching only
where everyone who can push to the repository is trusted to supply native code
to other PR builds. An unmerged PR can populate a base. Keep store signing
credentials out of the team.

1. Apply migrations through `20270101040000_lightning_delivery_scope.sql`.
   Create a dedicated Postgres login and grant it only `genuineci_cache_reader`
   with `inherit false`. This login can look up the scope of a live cache token.
   It cannot issue one.
2. Provision a password for `supabase_storage_admin`. In `supabase/.env.storage`
   set `DATABASE_URL` for this role, `AUTH_JWT_SECRET`, `ANON_KEY` and
   `SERVICE_KEY`. Use separate Storage signing material and matching anon and
   service_role JWTs. Protect server env files with mode 0600.
3. Add `lightning` to the existing Compose profiles alongside `dashboard`. Start
   `storage` and create the private bucket `genuineci-lightning` with a
   268435456 byte object limit via the internal Storage API. Keep the
   `lightning_data` volume persistent. No Storage port or API key is exposed to
   VMs.
4. In `supabase/.env.dashboard-api`, set `BUILD_CACHE_DB_URL` for the new login
   and `BUILD_CACHE_SERVICE_KEY` to the Storage service JWT. Only the
   `build-cache` function receives these settings.
5. In `supabase/.env.build`, set the public HTTPS endpoint and the
   comma-separated workflow paths. The repository's explicit Linux and macOS
   approvals must also allow these paths. An unrestricted Linux list does not
   grant cache access.

```dotenv
BUILD_CACHE_URL=https://ci.example.org/functions/v1/build-cache
LIGHTNING_WORKFLOWS=openci/apps/dashboard/android/apk.dart,openci/apps/dashboard/integration_test/dashboard_e2e.dart,openci/apps/dashboard/ios/archive.dart
```

## Prepare both helpers

Rebuild Lightning against a version of `openci_workflow` that supports
`OPENCI_CACHE_BACKEND=supabase`. For a local checkout, point the Lightning
dependency override at this repository's `packages/openci_workflow`, run
`dart pub get` and compile the standard `lib/src/build_apk.dart` (Linux x64) and
`lib/src/build_ipa.dart` (macOS arm64) entry points. R2-only helpers cannot use
this endpoint.

Dashboard E2E uses the same Android helper as release builds. Recompile and
update its pin when upgrading from release-only support. The embedded SDK must
accept `apksim-android-x64-debug-v1-` keys. The debug base has its own workflow
scope and key prefix. Each run builds a fresh Dart kernel for the current test
suite and defines.

Install the resulting executables as `/opt/openci/bin/build-apk` and
`/opt/openci/bin/build-ipa` in the corresponding images. To keep existing images
unchanged, upload each binary through the internal Storage API instead. Use its
lowercase SHA-256 hex digest for `<digest>` and the `sha256` field of its user
metadata. The REST upload takes a Base64-encoded JSON object in `x-metadata`.
Set these pins in `supabase/.env.build`.

| Platform | Private object path      | Pin in the worker environment |
| -------- | ------------------------ | ----------------------------- |
| Android  | `tools/android-<digest>` | `LIGHTNING_APK_SHA256`        |
| iOS      | `tools/ios-<digest>`     | `LIGHTNING_IOS_SHA256`        |

With a pin, the SDK checks the bytes before execution and removes the temporary
executable afterwards. A missing or invalid helper falls back to an ordinary
build. Jobs cannot upload tools.

## Verify and operate

Drain active jobs and recreate the build runtime, its Orchard relay if present,
Dashboard API and Kong. Ensure the guest can reach the public cache endpoint. An
unauthenticated GET should return 401. For Tailscale Funnel, check DNS from
inside the guest. If the host forwards MagicDNS to the CI bridge, resolve just
the Funnel hostname through a public resolver on that bridge. Keep the tailnet
and management network isolated.

Open a same-repository PR, then push a change that leaves native inputs
unchanged. Check each workflow log for `miss` and `saved=true` on the first run,
then `hit, skipped Gradle` or `hit, skipped Xcode archive` on fresh VMs. For
Dashboard E2E, verify both test targets run in apksim and finish successfully.
Record the restore, rebuild and total times. A successful Check alone can also
mean that Flutter performed a full build.

The final Dart step gets a random bearer. The function checks the live lease and
GitHub access on every GET and PUT. The server chooses the namespace from the
team, GitHub installation and repository, PR base branch, workflow, machine,
Flutter version and the secret versions delivered to the job. Pushes, forks,
manual jobs and cancelled runs cannot obtain new transfers.

After upgrading, teams with restricted delivery credentials may see a one-time
cache miss. Rotating a release-only key or a Hosting credential for a different
workflow no longer invalidates a PR's native build. Rotating a credential the PR
actually receives still changes the cache key.

Base writes are create-only. After each successful save the service checks up to
32 oldest objects under `bases/` and removes recognized bases older than seven
days through the Storage API. Idle deployments retain files until a later save.
Monitor disk usage and retire old pinned binaries separately. Clear
`LIGHTNING_WORKFLOWS` and restart the drained worker to disable caching.
