import 'dart:convert';
import 'dart:io';

import 'open_ci.dart';
import 'secret.dart';

Future<void> runIntegrationTest(
  OpenCI ci, {
  required String project,
  required String target,
  String? flavor,
  required List<Secret> secrets,
  required bool bundleRunnerCa,
}) async {
  final apk = await buildApk(
    ci,
    project: project,
    target: target,
    flavor: flavor,
    secrets: secrets,
    bundleRunnerCa: bundleRunnerCa,
  );
  final home = await Directory.systemTemp.createTemp('openci-apksim-');
  try {
    await _runTest(home, apk);
  } finally {
    await home.delete(recursive: true);
  }
}

Future<String> buildApk(
  OpenCI ci, {
  required String project,
  required String target,
  String? flavor,
  required List<Secret> secrets,
  required bool bundleRunnerCa,
  String flutter = 'flutter',
  String caPath = '/etc/ssl/certs/ca-certificates.crt',
}) async {
  final defines = secrets.isEmpty ? null : await ci.createEnvFile(secrets);
  try {
    // ci.run exits on failure, which would skip the cleanup below.
    Future<void> build({String? asset}) async {
      final process = await Process.start(
        flutter,
        [
          'build',
          'apk',
          '--debug',
          '--target-platform',
          'android-x64',
          '-t',
          target,
          if (flavor != null) ...['--flavor', flavor],
          if (defines != null) '--dart-define-from-file=${defines.path}',
          if (asset != null) '--dart-define=APKSIM_CA_ASSET=$asset',
          '--dart-define=INTEGRATION_TEST_SHOULD_REPORT_RESULTS_TO_NATIVE=false',
        ],
        workingDirectory: project,
        mode: ProcessStartMode.inheritStdio,
      );
      final status = await process.exitCode;
      if (status != 0) {
        throw StateError('Flutter APK build failed (exit $status).');
      }
    }

    if (bundleRunnerCa) {
      await _withRunnerCa(project, caPath, (asset) => build(asset: asset));
    } else {
      await build();
    }
  } finally {
    await defines?.delete();
  }
  final suffix = flavor == null ? '' : '-${flavor.toLowerCase()}';
  return '$project/build/app/outputs/flutter-apk/app$suffix-debug.apk';
}

// Dart may not find Android's trusted roots in apksim.
Future<void> _withRunnerCa(
  String project,
  String caPath,
  Future<void> Function(String) build,
) async {
  const asset = 'integration_test/runner-ca.crt';
  final pubspec = File('$project/pubspec.yaml');
  final original = await pubspec.readAsString();
  const section = 'flutter:\n  assets:\n';
  if (!original.contains(section)) {
    throw StateError('Expected a flutter assets section in pubspec.yaml.');
  }
  final ca = File('$project/$asset');
  await ca.create(exclusive: true);
  try {
    await File(caPath).copy(ca.path);
    try {
      await pubspec.writeAsString(
        original.replaceFirst(section, '$section    - $asset\n'),
      );
      await build(asset);
    } finally {
      await pubspec.writeAsString(original);
    }
  } finally {
    await ca.delete();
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
