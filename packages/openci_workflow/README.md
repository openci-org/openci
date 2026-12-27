# OpenCI Workflow SDK

Define OpenCI workflows in Dart. Use `OpenCI.init()` to choose a runner and
configure the events that start a workflow, then run checks with the SDK.

For example, a workflow in `openci/ci.dart` can analyze and test a Dart package
at the repository root on pull requests:

```dart
import 'package:openci_workflow/openci_workflow.dart';

Future<void> main() async {
  final ci = await OpenCI.init(
    workflowName: 'Dart CI',
    machine: MachineType.linuxMedium,
    ciTriggers: [CITrigger.pullRequest(branch: '*')],
  );

  await ci.dart.analyze();
  await ci.dart.test();
}
```

For packages published to pub.dev, add `await ci.pubDev.dryRun();` after the
tests to validate the package before release.

## Run CI on pull requests from forks

To opt in, add a separate Dart workflow under `openci/` on the target branch.
Use a dedicated trigger in its `OpenCI.init` call.

```dart
ciTriggers: [
  ForkCITrigger.pullRequest(branch: 'main', triggerPaths: ['lib/**', 'test/**']),
],
```

`ForkCITrigger.pullRequest()` matches all target branches. Keep regular PR,
push and release triggers in other files. OpenCI reads the workflow from the
target revision and tests the merged code. Fork runs start automatically and
consume CI time. Treat the code and dependencies as untrusted. Team secrets,
shared caches, PR comments, QR previews and golden uploads are unavailable.
Results appear in GitHub Checks.

## Reuse a file on a pull request

When caching is enabled, a same-repository pull request can reuse a file
across runs. Choose a key that changes when the inputs to the file change.
The first successful save wins until the entry expires.

```dart
const key = 'icons-linux-v2';
const path = 'build/icons.bin';
if (!await ci.cache.restore(key: key, path: path)) {
  await ci.run('dart run tool/generate_icons.dart');
  await ci.cache.save(key: key, path: path);
}
```

Paths can be absolute or relative to the workflow's current working directory.
Keys must match `[A-Za-z0-9][A-Za-z0-9_.:-]{0,255}`. Save one regular file
between 1 byte and 256 MiB. Keep credentials and secret-bearing files out of
the cache. Workflows on the same PR can share an entry when their loaded
secret versions match. Reserve the `apksim-android-x64-debug-v1-` and
`release-apk-v1-` prefixes for the Android runner and `ios-archive-v1-` for
the macOS runner.

`restore` returns `true` only after checking the size and SHA-256 digest and
replacing the destination. On a miss, rebuild as usual. `save` returns
`true` only when it creates an entry. Both return `false` on a transfer
failure or when the runner supplies no cache session. Ordinary file keys
are unavailable on pushes, forks and local runs.

## Build Flutter release APKs with Lightning on Linux PRs

For a same-repository pull request, select `MachineType.linuxMedium` or
`MachineType.linuxLarge` and `FlutterVersion.v3_50_3` in `OpenCI.init`.
Provision a consistent test signing key before building.

```dart
await ci.flutter.buildApk(
  isLightning: true,
  buildNumber: ci.runNumber.toString(),
);
```

The default APK includes ARMv7, ARM64 and x86-64. Pass `arm64Only: true`
for ARM64 devices. You can also supply `dir`, `flavor` and `dartDefines`.
The APK path stays under `build/app/outputs/flutter-apk/`. The normal
`buildApk()` call keeps caching off.

The first build runs Gradle. PRs in the same repository targeting the
same branch can reuse the signed base when the workflow file, loaded
secret versions and build inputs match. Each run rebuilds Dart.
Changing the ABI selection, flavor, defines or native inputs requires a
new base. Incompatible assets, signing keys, unavailable cache sessions
and older runners use Gradle.
Pushes and tags always use Gradle for release APKs.

Use Android API 24 or later and a single signer. Provide the usual
`android/key.properties` with `storeFile`, `storePassword`, `keyAlias` and
`keyPassword`. Relative keystore paths start at `android/app/`. A fresh
debug keystore on each worker prevents reuse. Use a dedicated PR key and
keep production signing credentials out of PR jobs.

Use standard Flutter versioning. Disable caching if custom native logic
embeds the build number outside the manifest, reads Dart sources or depends
on files or environment values outside the checkout. The base contains
native code and bundled assets. An unmerged PR can supply these files to
another PR. Enable reuse only when you trust all same-repository PR authors
and can share those files with them.

## Build Flutter iOS releases with Lightning on macOS PRs

Select `MachineType.macOsLatest` and `FlutterVersion.v3_50_3`. For a build
check without signing credentials, use the unsigned iPhoneOS archive.

```dart
await ci.flutter.pubGet(enforceLockfile: true);
final archive = await ci.flutter.buildIosArchive(
  isLightning: true,
  buildNumber: ci.runNumber.toString(),
);
```

For a standalone signed IPA, keep the usual signing parameters. Use a
dedicated test identity and only share credentials with trusted PR jobs.

```dart
final ipa = await ci.flutter.buildIpa(
  distributionMethod: IosDistributionMethod.adHoc,
  ascKeys: ascKeys,
  certificatePrivateKey: certificatePrivateKey,
  buildNumber: ci.runNumber.toString(),
  isLightning: true,
);
```

Both options default to `false`. The first build runs an Xcode archive.
Matching same-repository PRs can reuse it across checkouts when the base
branch, workflow file, loaded secret versions and native inputs match.
Lightning recompiles Dart for arm64, refreshes assets, symbols and build
numbers, and verifies the archive. Signed builds also require the original
signing identity and profile, sign the new code and run Xcode export.
The returned IPA path is ready for a separate distribution step.

Use the standard `Runner` target, `lib/main.dart` and Flutter versioning.
Flavors, custom defines, extra build arguments, unavailable helpers, pushes
and missing cache sessions use the ordinary Flutter build. Keep reuse off
for extensions or native scripts that embed per-run values. The archive
can contain code and assets from another unmerged PR. Enable reuse only
when you trust every same-repository PR author with those inputs.

## Flutter integration tests on Linux

Set `currentWorkingDirectory` to the Flutter project. For one entrypoint, use
`target` and optional `secrets` as before.

```dart
await ci.runIntegrationTest(
  target: 'integration_test/app_startup_test.dart',
);
```

To build one APK for multiple files, pass `targets` instead. Each
`IntegrationTestTarget` is a positional record `(String, List<Secret>)`.
Use an empty list for a test that needs no secrets.

```dart
await ci.runIntegrationTest(
  flavor: 'prod',
  targets: const [
    ('integration_test/admin_login_test.dart', [Secret('ADMIN_ACCOUNT')]),
    ('integration_test/player_login_test.dart', [Secret('PLAYER_ACCOUNT')]),
    ('integration_test/startup_test.dart', []),
  ],
);
```

The SDK generates a temporary entrypoint that registers each file's `main`
in its own Flutter test group in list order. Register tests synchronously.
All groups share the same process and the 180-second apksim timeout.
Reset shared state such as authentication between tests.

**All secrets are available to every test in the APK.** The list on each
record documents which secrets the file needs. Use separate calls when
tests require isolated credentials or a fresh app process.

The Linux CI image needs Android CLI with apksim and Mesa EGL/GLES.
Each call builds a debug x64 APK and starts a fresh headless instance.
Pass `flavor: 'prod'` to build with `--flavor prod` and run `app-prod-debug.apk`.
Optional `secrets` are compiled into the APK as Dart defines. Keep that APK private.

By default, the SDK bundles the Linux runner's trusted CA certificates because
Dart may not find Android's trusted roots in apksim. This requires an existing
`flutter.assets` list in `pubspec.yaml`. The SDK temporarily registers
`integration_test/runner-ca.crt` and passes its path through `APKSIM_CA_ASSET`.
The test must load the bundle into its Dart security context.
Pass `bundleRunnerCa: false` to skip bundling.

### Reuse an Android base across pull requests and default branch pushes

On a Linux runner with `FlutterVersion.v3_50_3`, pass
`cacheBaseApk: true` to `ci.runIntegrationTest`. This is off by default.
You can combine it with `flavor: 'prod'`. Each flavor and the build without
a flavor use separate bases. Older runners that don't support the requested
flavor build it with Gradle.

The first build uses Gradle and saves an unsigned x64 debug base without
the Dart kernel. PRs in the same repository targeting the same branch can
reuse it when the workflow file, loaded secret versions and build inputs
match. Changes to Dart files under `lib/`, `test/` and `integration_test/`
can keep the same base. Changes to Android inputs or dependencies rebuild it.

Pushes to the GitHub default branch share that branch's base with PRs
targeting it. For example, if the default is `develop`, a merge into
`develop` can reuse the PR build. Pushes to other branches, tags and
releases use Gradle. Configure a matching `CITrigger.push` to run on push.

The base contains Android resources, native code and Flutter assets.
Only opt in if you trust all same-repository PR authors to supply these
files to the default branch workflow, even before their PRs merge.
Use the standard build for custom Gradle logic that embeds credentials
or depends on Dart sources or external inputs.

On a cache hit, the runner rebuilds Dart with the current test inputs and
signs the APK with a temporary debug key. The Dart kernel, define file and
signing key stay on the runner. Leave caching off if your app requires a
specific signing certificate.

The SDK uses the runner's optional `/opt/openci/bin/build-apk` helper.
Runners without it and unsupported configurations use the usual Gradle
build. A failed build still fails the job.
