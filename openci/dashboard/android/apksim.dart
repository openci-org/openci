import 'dart:convert';
import 'dart:io';

import 'package:openci_workflow/openci_workflow.dart';

import '../../generated/paths.g.dart';
import '../../generated/secrets.g.dart';

Future<void> main() async {
  final dashboard = WorkspacePaths.root.apps.dashboard;
  final ci = await OpenCI.init(
    workflowName: 'Dashboard Android apksim',
    machine: MachineType.linuxMedium,
    flutterVersion: FlutterVersion.v3_50_3,
    currentWorkingDirectory: dashboard,
    cancelPreviousRuns: true,
    ciTriggers: [
      CITrigger.pullRequest(
        branch: '*',
        triggerPaths: [
          'apps/dashboard/android/**',
          'apps/dashboard/integration_test/**',
          'packages/openci_workflow/**',
          'openci/dashboard/android/apksim.dart',
          'openci/generated/**',
          '**/pubspec.yaml',
          'pubspec.yaml',
          'pubspec.lock',
        ],
      ),
    ],
  );

  if (!Platform.isLinux || ci.context is LocalContext) {
    throw StateError('Run in an isolated Linux CI checkout.');
  }
  await ci.placeFileFromBase64(
    dir: dashboard.android.app,
    fileName: 'google-services.json',
    base64Content: Secrets.googleServicesJsonBase64.value,
  );
  await ci.placeFileFromBase64(
    dir: dashboard.lib,
    fileName: 'firebase_options.dart',
    base64Content: Secrets.firebaseOptionsDartBase64.value,
  );

  final apk = await _buildApk(
    ci,
    project: '${ci.workspacePath}/$dashboard',
    target: 'integration_test/app_startup_test.dart',
    secrets: const [
      Secrets.dashboardPatrolEmail,
      Secrets.dashboardPatrolPassword,
    ],
  );
  final home = await Directory.systemTemp.createTemp('openci-apksim-');
  try {
    // Flutter needs EGL even with apksim's software renderer.
    await ci.run(
      'sudo -n apt-get -o Acquire::Retries=2 -qq update && '
      'sudo -n env DEBIAN_FRONTEND=noninteractive apt-get -o Acquire::Retries=2 '
      '-y -qq --no-install-recommends install libegl1 libgles2 libegl-mesa0 '
      'libgl1-mesa-dri',
    );
    await _runTest(home, apk);
  } finally {
    await home.delete(recursive: true);
  }
}

Future<String> _buildApk(
  OpenCI ci, {
  required String project,
  required String target,
  required List<Secret> secrets,
}) async {
  final defines = await ci.createEnvFile(secrets);

  try {
    final pubspec = File('$project/pubspec.yaml');
    final original = await pubspec.readAsString();
    final asset = _prepareCaAsset(pubspec, original);
    try {
      await ci.run(
        'flutter build apk --debug --target-platform android-x64 -t "$target" '
        '--dart-define-from-file="${defines.path}" '
        '--dart-define=APKSIM_CA_ASSET=$asset '
        '--dart-define=INTEGRATION_TEST_SHOULD_REPORT_RESULTS_TO_NATIVE=false',
      );
    } finally {
      await pubspec.writeAsString(original);
      await File('$project/$asset').delete();
    }
  } finally {
    await defines.delete();
  }

  return '$project/build/app/outputs/flutter-apk/app-debug.apk';
}

// Dart may not find Android's trusted roots in apksim.
String _prepareCaAsset(File pubspec, String original) {
  const asset = 'integration_test/runner-ca.crt';
  const section = 'flutter:\n  assets:\n';
  if (!original.contains(section)) {
    throw StateError('Flutter assets section missing.');
  }

  final ca = File('${pubspec.parent.path}/$asset');
  ca.createSync(exclusive: true);
  try {
    File('/etc/ssl/certs/ca-certificates.crt').copySync(ca.path);
    pubspec.writeAsStringSync(
      original.replaceFirst(section, '$section    - $asset\n'),
    );
    return asset;
  } catch (_) {
    pubspec.writeAsStringSync(original);
    ca.deleteSync();
    rethrow;
  }
}

Future<void> _runTest(Directory home, String apk) async {
  const instanceName = 'openci';
  const cli = 'android';
  const args = ['--no-metrics', 'apksim', '--'];
  final env = {
    'HOME': home.path,
    'PATH': Platform.environment['PATH']!,
    'LANG': 'C.UTF-8',
    'ANDROID_CLI_APKSIM': '1',
    'ANDROID_CLI_DISABLE_ANALYTICS': '1',
    'CI': 'true',
    'XDG_RUNTIME_DIR': home.path,
    'EGL_PLATFORM': 'surfaceless',
    'LIBGL_ALWAYS_SOFTWARE': '1',
    'LP_NUM_THREADS': '2',
  };

  final sim = await Process.start(
    cli,
    [
      ...args, apk, '--instance', instanceName, '--headless', '--fresh',
      '--renderer', 'software', '--audio', 'null', '--timeout', '180',
      // Avoid the Impeller crash in Mesa for this debug APK only.
      '--', '--ez', 'enable-impeller', 'false',
    ],
    includeParentEnvironment: false,
    environment: env,
  );

  // Do not forward Firebase logs or widget dumps containing credentials.
  final output = sim.stdout.drain<void>();
  final result = ApksimResult();
  final lines = sim.stderr
      .transform(const Utf8Decoder(allowMalformed: true))
      .transform(const LineSplitter());
  await for (final line in lines) {
    final event = result.consume(line);
    if (event != null) stdout.writeln(event);
    if (event == 'All tests passed!' || event == 'Some tests failed.') {
      // Flutter leaves the activity open after reporting the suite result.
      await Process.run(
        cli,
        [...args, 'ctl', instanceName, 'quit'],
        includeParentEnvironment: false,
        environment: env,
      );
    }
  }
  await output;
  final status = await sim.exitCode;
  if (!result.passed(status)) {
    throw StateError('Flutter integration test failed (apksim exit $status).');
  }
}

class ApksimResult {
  bool _completed = false;
  bool _failed = false;

  String? consume(String line) {
    if (line.contains('Fatal signal') || line.contains('FATAL EXCEPTION')) {
      _failed = true;
      return 'Android crashed';
    }
    if (line.contains('mmap failed')) return 'Dart memory mapping failed';
    if (line.contains('Timed out waiting for')) return 'Widget wait timed out';
    if (line.contains('EXCEPTION CAUGHT BY FLUTTER TEST')) {
      return 'Flutter test exception';
    }
    if (line.endsWith(': Some tests failed.')) {
      _failed = true;
      return 'Some tests failed.';
    }
    if (line.endsWith(': All tests passed!')) {
      _completed = true;
      return 'All tests passed!';
    }
    return null;
  }

  bool passed(int exitCode) => exitCode == 0 && _completed && !_failed;
}
