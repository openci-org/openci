---
name: configure-android-patrol
description: Write or review an OpenCI workflow that runs Flutter Patrol tests on an Android emulator, including on runners with limited memory.
---

# Configure Android Patrol in OpenCI

Build the debug app and test APKs before launching the emulator. In `openci_workflow` 0.9.3 and later, `prepareApk()` stops Gradle by default after a successful build. This frees Gradle's memory before the emulator boots and lowers peak RAM usage on the runner.

Use the Flutter app as the workflow's `currentWorkingDirectory` so `testWithoutBuilding()` can find the APKs and test manifest from `prepareApk()`. Substitute the project's Patrol test target in this example.

```dart
await ci.patrol.prepareApk(targets: ['patrol_test/smoke_test.dart']);

final emulator = await ci.launchAndroidEmulator();
try {
  await ci.patrol.testWithoutBuilding(device: emulator.id);
} finally {
  await emulator.dispose();
}
```
