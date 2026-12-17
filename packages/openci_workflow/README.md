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
