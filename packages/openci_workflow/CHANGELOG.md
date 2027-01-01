# Changelog

## Unreleased

- Add `webContentHash` to `ci.flutter.buildWeb()` for content-hashed web assets and entrypoints.
- **Breaking** `CITrigger` now uses Dart object identity and keeps the supplied path lists directly. Use `type` and `tag` to inspect triggers. Custom implementations must provide both getters.
- **Breaking** Removed the `CITriggerPatterns` extension and its `map`, `maybeMap`, `mapOrNull`, `when`, `maybeWhen` and `whenOrNull` methods.

## 0.27.5

- Add `isLightning` to `ci.flutter.buildIpa()` and add `ci.flutter.buildIosArchive()` for unsigned iOS validation. Compatible macOS PR jobs can reuse a native archive and rebuild Flutter code and assets.

## 0.27.4

- Add `buildNumber` and `arm64Only` to `ci.flutter.buildApk()`. Set `isLightning: true` to reuse a signed release base across jobs on the same PR on supported Linux runners.

## 0.27.3

- Reuse the Android base APK on pushes to the repository's default branch with `cacheBaseApk: true`. Matching PRs and pushes can populate the same cache on supported OpenCI executors.

## 0.27.2

- Support `cacheBaseApk: true` with `flavor` in `ci.runIntegrationTest()`. Each flavor has its own base APK on supported runners. Older runners use Gradle.

## 0.27.1

- Delegate `cacheBaseApk` to the Linux runner. Runners without the helper still build the test APK with Gradle.

## 0.27.0

- Opt into reusing a debug Android base across PR runs with `ci.runIntegrationTest(cacheBaseApk: true)`. The SDK recompiles Dart with the current test inputs and falls back to Gradle when the base cannot be reused.

## 0.26.0

- Add `ci.cache.restore()` and `ci.cache.save()` to reuse individual files across runs of the same pull request. Both return `false` when caching is unavailable.

## 0.25.1

- Report the failing apksim test entrypoint, line and column when available, plus recognized exception types and common finder errors. Keep raw Flutter logs private.

## 0.25.0

- Pass `targets` as (path, secrets) records to `ci.runIntegrationTest()` to run multiple Flutter test files in one APK and one apksim instance. The existing `target` and `secrets` arguments still work for a single file.

## 0.24.0

- Add an optional `flavor` to `ci.runIntegrationTest()` to build and run a flavored Android APK on apksim.

## 0.23.1

- `ci.runIntegrationTest()` now bundles the Linux runner's CA certificates by default. This requires an existing `flutter.assets` list in `pubspec.yaml`. Pass `bundleRunnerCa: false` to opt out.

## 0.23.0

- Add `ci.runIntegrationTest()` for one Flutter test entrypoint on Linux apksim, with optional secrets and runner CA bundling.

## 0.22.0

- Add `ci.createEnvFile(secrets)` to write selected secrets to a temporary JSON file for Flutter's `--dart-define-from-file`. It returns a `File` with owner-only permissions. Delete it in a `finally` block after use.

## 0.21.2

- Request 3 CPU cores per Android emulator on `MachineType.linuxLarge` for both `ci.patrol.runTest()` and `ci.launchAndroidEmulator()`. The RAM request stays at 6 GiB. Other machines still request 2 cores.

## 0.21.1

- Request 6 GiB of RAM per Android emulator on `MachineType.linuxLarge` for both `ci.patrol.runTest()` and `ci.launchAndroidEmulator()`. Other machines keep their existing memory settings.

## 0.21.0

- **Breaking** Remove `PatrolTestResult.previewUrl`. Use `previewUrls` for all recordings or `previewUrls.firstOrNull` for the previous behavior.
- Include all recording links in one pull request comment when `commentRecording` is enabled.

## 0.20.0

- Pass `verbose: true` to `ci.patrol.runTest()` or `ci.patrol.testWithoutBuilding()` to enable detailed Patrol CLI logs during test execution. APK build logging stays unchanged.

## 0.19.0

- Pass `commentRecording: true` to `ci.patrol.runTest()` to record the test run and add or update a pull request comment with a “Watch recording” link, even if the test fails.

## 0.18.2

- Revert the Patrol diagnostics added in 0.18.1. Recording, uploads, and preview URLs work as they did in 0.18.0.

## 0.18.1

- Report the Patrol CLI exit code on failure. When video capture returns no preview URL, check for a local MP4 and report the sizes of Patrol recordings left on the Android emulator before it shuts down.

## 0.18.0

- Add `FlutterVersion.v3_50_3` to select Flutter 3.50.3 in workflows.

- Add `ci.pubDev.dryRun()` to validate a package before publishing. It runs `dart pub publish --dry-run` in the workflow directory by default. Pass `dir` to select another package in the workspace.

## 0.17.0

- **Breaking change.** Replace `ci.dart.publishToPubDev()` with `ci.pubDev.publish()`. The arguments and return type are unchanged.

- **Breaking change.** Removed `OpenCI.startVirtualBle()`, `VirtualBleSession`, and `VirtualBlePeer`.

## 0.16.0

- **Breaking change.** `ci.patrol.test()` has been removed. Use `ci.patrol.runTest()` to build the APKs and run tests on an Android emulator. To use an existing device, call `ci.patrol.prepareApk()` followed by `ci.patrol.testWithoutBuilding(device: ...)`.
- Android Patrol tests now record at 540×960 when `captureVideo: true`. The smaller frame size reduces the risk of the CI emulator's encoder missing the final screens.
- Pass secrets in `env` to `ci.patrol.prepareApk()` or `ci.patrol.runTest()` to make them available during the Android build.
- `ci.shorebird.releaseIos()` now accepts `buildNumber` to set the iOS build number.

## 0.15.0

- **Breaking:** Remove `patrol.testWithVirtualBle()`. Workflows can manage a virtual radio with `startVirtualBle()`.

## 0.14.4

- `ci.flutter.buildWeb()` now builds with WebAssembly by default. Pass `wasm: false` to keep the previous JavaScript-only app build.

## 0.14.3

- Call `await ci.github.comment(body: 'Tests passed')` to post a Markdown comment on the pull request that triggered the workflow.

## 0.14.2

- Add `captureVideo: true` to `patrol.testWithoutBuilding()` to record each test on an Android emulator. This requires a Patrol CLI version that supports `test-without-building --record-video`.

## 0.14.1

- `flutter.deployAabToPlayConsole()` retries the same edit once when Google Play requires `changesNotSentForReview=true`. The CI log then prompts you to send the saved changes for review from Play Console.

## 0.14.0

- Add `MachineType.linuxLarge` for Linux jobs that need 4 vCPUs and 16 GiB of RAM. Add a `linuxLarge` case to exhaustive switches on `MachineType`.

## 0.13.1

- Add `emulator.ble.turnOn()` and `emulator.ble.turnOff()` to set a BLE-capable Android emulator's Bluetooth state and wait for it to take effect.

## 0.13.0

- **Breaking change.** Rename the `paths:` argument and `.paths` getter on push and pull request triggers to `triggerPaths:` and `.triggerPaths`. Existing glob patterns work as written.

## 0.12.3

- `flutter.deployAabToPlayConsole()` now reports Google Play's error message, status, and reason codes in CI logs when a deployment fails. Credentials and URLs are redacted.

## 0.12.2

- `flutter.deployIpaToTestFlight()` selects the app whose bundle ID exactly matches the IPA across all App Store Connect result pages, including when development variants share the same prefix.

## 0.12.1

- Add `flutter.goldenTest()` to run `flutter test --no-pub --tags golden`.
- Add `tags` and `noPub` to `flutter.unitTests()` to filter tests by tag expression and skip dependency resolution.

## 0.12.0

- **Breaking change.** `OpenCI()`, `OpenCI.init()`, and the three Shorebird release helpers take a `FlutterVersion` enum. Replace `'3.47.8'` or `FlutterVersion.v3_47_8.value` with `FlutterVersion.v3_47_8`. `OpenCI.flutterVersion` now returns `FlutterVersion?`. Omit the workflow pin to use the build image's default SDK.

## 0.11.0

- `OpenCI.init()` and `OpenCI()` now default `cancelPreviousRuns` to `true`. Once the updated planner is deployed, new PR jobs supersede eligible older runs of the same workflow, including for existing workflows that omit the option. Set `cancelPreviousRuns: false` to let every revision finish.

## 0.10.0

- **The Linux Small and Large presets have been removed.** Use `MachineType.linuxMedium` for 2 vCPUs and 8 GiB of RAM. Replace `linuxSmall` and `linuxLarge` in workflow definitions and remove their cases from exhaustive switches.

## 0.9.3

- `patrol.prepareApk()` now stops Gradle after a successful Android build to free memory before starting an emulator. Pass `stopGradleDaemon: false` to reuse the daemon for later builds.

## 0.9.2

- Add `patrol.prepareApk()` to build the Android debug app and test APKs with a Patrol test manifest, and `patrol.testWithoutBuilding(device: ...)` to run those APKs on the selected device.
- Add `launchAndroidEmulator()` to start a headless Android emulator and wait for it to boot. Use its `id` with Patrol and call `dispose()` after the test.

## 0.9.1

- Add optional `dartDefines`, `dartDefineFromFiles`, and `buildNumber` parameters to `flutter.buildIpa()`. Both the iOS configuration step and the signed IPA build receive these options.

## 0.9.0

- Add `MachineType.linuxLarge` for 4 vCPUs and 8 GiB of RAM. Include the new preset in exhaustive switches over `MachineType`.

## 0.8.1

- Add `flutter.buildWeb()` for release builds, with an optional `noPub` flag to skip dependency resolution.

## 0.8.0

- **Breaking:** Replace `MachineType.linuxLatest` with `MachineType.linuxSmall` (1 vCPU, 2 GiB) or `MachineType.linuxMedium` (2 vCPUs, 4 GiB). Update exhaustive switches to handle both presets.

## 0.7.0

- **Removed `shorebird.releaseApk()`.** Use `shorebird.releaseAndroid()` to get the absolute `apkPath` and `aabPath` from one Shorebird release. For APK-only distribution, read the returned record's `apkPath` field.

## 0.6.4

- Look up TestFlight encryption declarations by filtering the declaration collection by app ID. This fixes an App Store Connect `404 PATH_ERROR` during export compliance.
- Include Apple's error code, title, and detail in TestFlight API failures so the CI log explains which request failed and why.

## 0.6.3

- Add `TestFlightExportCompliance.standardEncryption` to `flutter.deployIpaToTestFlight()` to declare standard encryption and explicitly answer whether the app will be distributed in France.
- Add `flutter.applyTestFlightExportCompliance()` to apply the same answers to an existing build after Apple reviews its documentation.

## 0.6.2

- Show the configured `groups` aliases in the error when Firebase App Distribution rejects a release with `INVALID_ARGUMENT`.

## 0.6.1

- Add optional `groups` (Firebase group aliases) and `testers` (email addresses) to `flutter.deployApkToFirebaseAppDistribution()` and `flutter.deployAabToFirebaseAppDistribution()`. Omit both to upload only.

## 0.6.0

- Select an Orchard Vetu Linux worker in an enabled pilot repository with `machine: MachineType.linuxLatest`. Workflows default to `MachineType.macOsLatest`.
- `MachineType` gains a second enum value. Add a `linuxLatest` case to exhaustive switches when upgrading.

## 0.5.3

- Add `firebase.functions.deploy()` using the installed Firebase CLI, with explicit project selection, optional codebase selection, and temporary service account authentication.

## 0.5.2

- Add `patrol.testWithVirtualBle()` to build a Patrol target once and run it on two iOS Simulators.
- Support test paths in `dart.test()`, locked dependency resolution with `flutter.pubGet()` and `noPub` in `flutter.staticAnalysis()`.
- Add `startVirtualBle()` to exchange GATT values between two simulator apps using a loopback WebSocket server and two Bumble devices.

## 0.5.1

- Export `FlutterVersion` with `v3_44_8` and `v3_47_8`. Each member exposes its release string through `.value`.

## 0.5.0

- Add `CITrigger.release(tag: 'v*')` for GitHub Release publication. Omitting `tag` accepts every published release, including pre-releases. Requires the updated webhook planner and a GitHub App subscribed to Release events.
- **Breaking:** `CITrigger` has a third union case. Update exhaustive pattern matches; `branch` and `paths` are null for release triggers. Use `copyWith` on a specific union case instead of the base `CITrigger` type.

## 0.4.8

- Add an optional `env` list to `patrol.test()` for passing `Secret` values to tests as Dart defines. Tests can read each value by its original key with `String.fromEnvironment`.

## 0.4.6

- Add `dart.runBuildRunner()` to generate code once in the workflow directory or a package selected by `dir`.

## 0.4.4

- Add `patrol.test()` using the project's resolved Patrol CLI, with explicit device selection, test targets, directory override and additional CLI arguments. Stream command output and throw on failure so callers can dispose simulators in `finally`.

## 0.4.3

- Add `launchIosSimulator()` to create a fresh simulator and wait for startup, with configurable device, runtime, and boot timeout. Return its UDID and a `dispose()` method to shut down and delete it; clean up after boot failures.

## 0.4.2

- Add `dart.test()` with an optional working directory.

## 0.4.1

- Add `dart.analyze()` with an optional working directory and configurable fatal info and warning diagnostics.
- Add `dart.publishToPubDev()` with Google service account authentication, temporary pub credentials, and an optional skip for versions already published. Return the package name, version, URL, and publication status. Use pub's normal validation with `--force`, without an extra dry run.

## 0.4.0

- **Breaking:** `firebaseHosting.deployPreview()` now returns `FirebaseHostingPreview` with `url` and the actual Firebase `expiresAt` in UTC. Replace uses of the previous `Uri` result with `preview.url`; live `deploy()` still returns `Uri`.
- Add optional `DateTime expiresAt` to `pullRequest.postQrCode()` to display an explicit expiration time in English or Japanese PR comments. Pass `preview.expiresAt` to reuse the Hosting expiry. Omitting it leaves out the expiry line; display requires the updated executor.

## 0.3.1

- Read static Hosting settings from `firebaseConfigPath` in `deploy()` and `deployPreview()`, including public paths, ignore patterns, routing and response headers. Select multi-site configurations by site ID or deploy target, with optional public-directory overrides.

## 0.3.0

- Add `openCI.context` with typed push, pull request and local execution metadata. CI context includes repository/run identity and the exact checkout SHA; PR head and verified base SHAs remain distinct.
- **Breaking:** Remove `GoCI` and `OpenCI.go`, including the Go format, vet,
  and test helpers.
- Add `openCI.firebaseHosting.deploy()` and `deployPreview()` with in-memory service account authentication and direct Hosting REST uploads. Both return a serving URL for use with PR QR comments.
- Reuse preview channel IDs with a one-hour default expiry and one retained previous release. Bound previews to 20 per site by default, cleaning expired and then least recently updated OpenCI-managed previews without deleting live or unrelated channels.

## 0.2.9

- Document `openci/pr-qr` as the branch for new pull request QR images and how
  to keep images in older comments available.

## 0.2.8

- Update CLI installation and secret-sync examples to use `openci_cli_plus` and
  the `openci` command. Document the QR image branch transition for existing PRs.

## 0.2.7

- Show the workflow name in PR QR comments, with the app version and build number when available. Keep CI run numbers internal so GitHub does not link them to unrelated PRs.
- Automatically retain Firebase App Distribution's uploaded app version and build number for iOS and Android tester URLs. Existing upload and `postQrCode` calls continue to work; other URLs can pass the optional `version` and `buildNumber` arguments.

## 0.2.6

- Add `PostQrCodeSize` (`small`, `medium`, `large`, and `PostQrCodeSize.custom(width: ..., height: ...)`) and the optional `size` argument to `openCI.pullRequest.postQrCode(...)`, defaulting to `PostQrCodeSize.medium`.

## 0.2.5

- Return the tester URL from `deployApkToFirebaseAppDistribution`.

## 0.2.4

- Add `openCI.pullRequest.postQrCode(url: ..., lang: ...)` for posting a web URL and a QR code on the originating PR. Each workflow updates its comment on subsequent successful runs. Comments support English and Japanese.
- Return the tester URL from `deployIpaToFirebaseAppDistribution`.

## 0.2.3

- Add opt-in `OpenCI.init(cancelPreviousRuns: true)` for PR workflows. A new
  commit's scheduled run cancels older opted-in queued/running jobs for the same
  repository, PR and workflow file. Push runs and same-commit reruns are retained.

## 0.2.2

- Add `OpenCI.dart.checkFormat()` to check tracked and non-ignored new Dart
  files without rewriting them, with an optional working directory.

## 0.2.1

- Add optional `OpenCI.init(flutterVersion: '3.47.8')` metadata. CI selects the
  declared release through FVM before resolving dependencies. Omitted or null
  values use the image's default Flutter SDK; local runs keep their current SDK.

## 0.2.0

- **Breaking:** Rename `CITrigger.whenChanged` to `CITrigger.paths` for push and
  pull-request triggers. Replace `whenChanged:` arguments and `.whenChanged`
  property access with `paths:` and `.paths`.
- Document changed-path filtering, skipped GitHub Checks, and migration to
  `paths`. Triggers without a path condition continue to run on matching events
  and branches.
- Remove direct Loki log forwarding through `LOKI_URL`. Commands continue to
  stream stdout and stderr; the OpenCI executor captures and persists these logs
  in Firebase SQL Connect.

## 0.1.6

- Add `OpenCI.runNumber` to read the server-assigned team sequence from
  `OPENCI_RUN_NUMBER`, with validation and guidance for local workflows.

## 0.1.5

- Add `Secret` references with the original environment name in `.key` and lazy
  runtime access through `.value`, for secret definitions generated by the OpenCI CLI.

## 0.1.4

- Add `OpenCI.go.format()`, `OpenCI.go.vet()`, and `OpenCI.go.test()` to format Go files and run checks with an optional working directory, using the preinstalled Go toolchain.
- Expose the `OpenCI` constructor with an injectable command runner, replacing `OpenCI.forTesting()`.
- Add value equality and `copyWith()` to signing credential models while keeping credential values out of `toString()`.

## 0.1.3

- Add `OpenCI.shorebird.releaseApk()` to build a universal Android APK with Shorebird and return its absolute path, with flavors, Dart defines, Flutter arguments, and dry runs.
- Add `OpenCI.shorebird.releaseAab()` to build Android App Bundles with Shorebird and return the selected variant's absolute AAB path, with flavors, Dart defines, Flutter arguments, and dry runs.
- Add `OpenCI.shorebird.releaseIos()` to prepare iOS signing for an explicit bundle ID, build with Shorebird's selected Flutter version, and return the exported IPA path. Support flavors, Dart defines, Flutter arguments, and dry runs.
- Add `FlutterCI.deployAabToPlayConsole()` with service account authentication, streamed AAB uploads, and Google Play edit commits. Default to internal testing, with configurable tracks and optional draft releases.
- Add `FlutterCI.deployIpaToTestFlight()` with App Store Connect API authentication, streamed IPA uploads, and polling until Apple finishes processing the build.
- Add `FlutterCI.deployAabToFirebaseAppDistribution()` with Google Play integration checks, service account authentication, streamed AAB upload, and processing completion checks.
- Add `FlutterCI.deployApkToFirebaseAppDistribution()` with an explicit Android Firebase App ID, service account authentication, streamed upload, and processing completion checks.
- Return the absolute path of the exported IPA from `FlutterCI.buildIpa()`, rejecting missing or ambiguous exports.
- Add `FlutterCI.deployIpaToFirebaseAppDistribution()` using the REST API with service account OAuth, automatic Firebase App ID detection, streamed uploads, bounded processing polls, and optional release notes and tester distribution. No Node.js or Firebase CLI is required.

## 0.1.2

- Add optional `tz` and `excludeTags` arguments to `FlutterCI.unitTests()`, preserving existing defaults when omitted.
- Add the `TimeZone` enum with `asiaTokyo` and `utc` values for typed time zone selection.

## 0.1.1

- Add `FlutterCI.buildApk()` and `FlutterCI.buildAab()` with optional product flavor and working-directory arguments.
- Add configurable fatal-info, fatal-warning, and analytics flags to `FlutterCI.staticAnalysis()`, suppressing analytics by default.
- Pass flavor names as literal shell arguments and expand Flutter helper test coverage.

## 0.1.0

- Publish the initial OpenCI workflow SDK with push and pull-request triggers, shell commands, Flutter helpers, and workspace file utilities.
- Stream command output to the terminal and optionally to Loki.
- Keep runtime dependencies independent of the OpenCI server packages.
