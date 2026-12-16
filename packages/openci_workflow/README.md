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

## Run scenarios from one debug APK

After `OpenCI.init()`, build the bundle once and reuse it on a connected
Android device. Provide `test_driver/integration_test.dart` calling
`integrationDriver()` and an `integration_test/bundle.dart` entrypoint
that reads `PlatformDispatcher.instance.defaultRouteName` and registers
the selected test for each route (for example, `/e2e/player-diary`).
Reject unknown routes so a missing test cannot pass silently.

```dart
final artifact = await ci.flutter.buildApkForIntegrationTest();

await ci.matrix(
  machine: MachineType.linuxMedium,
  values: ['player-diary', 'coach-diary'],
  run: (job, scenario) async {
    await job.flutter.runIntegrationTest(
      apk: artifact,
      scenario: scenario,
    );
  },
);
```

The SDK executes values sequentially in the same checkout and stops on
failure. Jobs inherit the parent configuration unless overridden. Machine
and Flutter version overrides are metadata only. There is no VM scheduling,
APK transfer or device provisioning in this API yet.
