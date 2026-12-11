---
name: configure-android-patrol
description: Write or review an OpenCI workflow that runs Flutter Patrol tests on an Android emulator, including on runners with limited memory.
---

# Configure Android Patrol in OpenCI

Use `ci.patrol.runTest()` by default for Android Patrol workflows. Set the workflow's `currentWorkingDirectory` to the Flutter app and pass the project's Patrol test targets.

```dart
await ci.patrol.runTest(
  targets: ['patrol_test/app_startup_test.dart'],
);
```

`runTest()` builds the debug APKs, stops Gradle to free memory, starts an Android emulator, and runs the tests. It disposes the emulator after either success or failure.

For tests that read credentials with `String.fromEnvironment`, pass the corresponding generated `Secret` references in `env`. Set `captureVideo: true` when a recording is needed.

Use `prepareApk()` and `testWithoutBuilding()` separately when the workflow needs to configure the emulator between building and testing, or reuse a device across runs.
