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
secret versions match.

`restore` returns `true` only after checking the size and SHA-256 digest and
replacing the destination. On a miss, rebuild as usual. `save` returns
`true` only when it creates an entry. Both return `false` on a transfer
failure or when the runner supplies no cache session, including local runs,
pushes and forks.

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

### Reuse an Android base across PR commits

On a Linux runner with `FlutterVersion.v3_50_3` and no flavor, pass
`cacheBaseApk: true` to `ci.runIntegrationTest`. This is off by default.
The first build uses Gradle and saves an unsigned x64 debug base without
the Dart kernel. The base still contains the Android resources, native code
and Flutter assets. Only opt in when these can be shared with other jobs
in the same PR cache scope. Use the standard build for custom Gradle logic
that embeds credentials or depends on Dart sources or external inputs.

On a hit the SDK runs `flutter build bundle` with the current suite and
defines, checks the non-kernel assets and native libraries, then inserts the
fresh kernel, aligns and signs the APK with a temporary debug key. Apps
that require a specific signing certificate should leave caching off.
The Dart kernel, define file and signing key stay on the runner.

Dart edits under `lib/` and `integration_test/` can reuse the base.
Other repository inputs, Android configuration, the target list and SDK
version affect the cache key. Missing or incompatible entries, unsupported
configurations and cache failures use the usual Gradle build.
The optimized path requires Git, Info-ZIP, keytool and Android Build Tools
36.0.0.
