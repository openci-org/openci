---
name: configure-android-patrol
description: Write or review an OpenCI workflow that runs Flutter Patrol tests on an Android emulator, including recording video, posting recording links to GitHub pull requests, and running on memory-constrained runners.
---

# Configure Android Patrol in OpenCI

## Record a test and link it on the pull request

For a single recording with `openci_workflow` 0.16.0 or later, use the Dashboard pattern below. `runTest()` builds the APKs and manages the emulator. Keep any project-specific `targets` and `env` arguments on that call.

```dart
final result = await ci.patrol.runTest(captureVideo: true);
final url = result.previewUrls.firstOrNull;
if (url == null || url.isEmpty) {
  throw StateError('Android Patrol produced no recording URL.');
}
await ci.github.comment(body: '[Android Patrol の録画を見る]($url)');
```

Check that the project's pinned `patrol_cli` supports the recording flags by running `dart run patrol_cli:main test-without-building --record-video --video-size 540x960 --video-output-dir build/patrol-videos --help`. Support for recording in `patrol test` alone is insufficient.

This posts the first recording link after a successful PR run. The URL check fails the workflow if a required recording is missing. If failure recordings are requested, catch `PatrolTestFailure`, read `error.result.previewUrls`, and rethrow after commenting.

## Manage the emulator explicitly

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
