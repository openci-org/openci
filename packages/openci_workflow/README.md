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

Set `currentWorkingDirectory` to the Flutter project and run one entrypoint per call.

```dart
await ci.runIntegrationTest(
  target: 'integration_test/app_startup_test.dart',
);
```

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
