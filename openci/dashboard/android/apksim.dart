import 'dart:convert';
import 'dart:io';

import 'package:openci_workflow/openci_workflow.dart';

import '../../generated/paths.g.dart';
import '../../generated/secrets.g.dart';

const _cli =
    'https://dl.google.com/android/cli/1.1.17205650/linux_x86_64/android-cli';
const _sha256 =
    'b212fd14721f4d8eb384da72901230546bc67277a211eb1f41ef32f964896981';
const _target = 'integration_test/app_startup_test.dart';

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

  final home = await Directory.systemTemp.createTemp('dashboard-apksim-');
  try {
    final defines = File('${home.path}/defines.json');
    await defines.writeAsString(
      jsonEncode({
        for (final secret in [
          Secrets.dashboardPatrolEmail,
          Secrets.dashboardPatrolPassword,
        ])
          secret.key: secret.value,
      }),
    );
    // Bundle the runner's trusted roots only in this test APK. Android's
    // certificate store may be unavailable to Dart in apksim.
    const asset = 'integration_test/runner-ca.crt';
    final project = '${ci.workspacePath}/$dashboard';
    final ca = File('$project/$asset');
    final pubspec = File('$project/pubspec.yaml');
    final original = await pubspec.readAsString();
    const section = 'flutter:\n  assets:\n';
    if (!original.contains(section)) {
      throw StateError('Dashboard Flutter assets section missing.');
    }
    await ca.create(exclusive: true);
    try {
      await File('/etc/ssl/certs/ca-certificates.crt').copy(ca.path);
      await pubspec.writeAsString(
        original.replaceFirst(section, '$section    - $asset\n'),
      );
      await ci.run(
        'GRADLE_OPTS="-Dorg.gradle.workers.max=2 -Dorg.gradle.daemon=false" '
        'flutter build apk --debug --target-platform android-x64 -t $_target '
        '--dart-define-from-file="${defines.path}" '
        '--dart-define=APKSIM_CA_ASSET=$asset '
        '--dart-define=INTEGRATION_TEST_SHOULD_REPORT_RESULTS_TO_NATIVE=false',
      );
    } finally {
      await pubspec.writeAsString(original);
      await ca.delete();
    }
    await defines.delete();

    // Flutter needs EGL even with apksim's software renderer.
    await ci.run(
      'sudo -n apt-get -o Acquire::Retries=2 -qq update && '
      'sudo -n env DEBIAN_FRONTEND=noninteractive apt-get -o Acquire::Retries=2 '
      '-y -qq --no-install-recommends install libegl1 libgles2 libegl-mesa0 '
      'libgl1-mesa-dri',
    );
    await ci.run(
      'cd "${home.path}" && curl -fsSL --retry 3 $_cli -o android-cli && '
      'echo "$_sha256  android-cli" | sha256sum -c - && chmod 700 android-cli',
    );
    await _runTest(
      home,
      '${ci.workspacePath}/$dashboard/build/app/outputs/flutter-apk/app-debug.apk',
    );
  } finally {
    await home.delete(recursive: true);
  }
}

Future<void> _runTest(Directory home, String apk) async {
  final cli = '${home.path}/android-cli';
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
      ...args, apk, '--instance', 'dashboard', '--headless', '--fresh',
      '--renderer', 'software', '--audio', 'null', '--timeout', '180',
      // Avoid the Impeller crash in Mesa for this debug APK only.
      '--', '--ez', 'enable-impeller', 'false',
    ],
    includeParentEnvironment: false,
    environment: env,
  );

  // Do not forward Firebase logs or widget dumps containing credentials.
  final output = sim.stdout.drain<void>();
  final result = DashboardResult();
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
        [...args, 'ctl', 'dashboard', 'quit'],
        includeParentEnvironment: false,
        environment: env,
      );
    }
  }
  await output;
  final status = await sim.exitCode;
  if (!result.passed(status)) {
    throw StateError('Dashboard sign-in test failed (apksim exit $status).');
  }
}

class DashboardResult {
  bool _signedIn = false;
  bool _completed = false;
  bool _failed = false;

  String? consume(String line) {
    if (line.contains('Fatal signal') || line.contains('FATAL EXCEPTION')) {
      _failed = true;
      return 'Android crashed';
    }
    if (line.endsWith('E2E: sign-in screen ready')) {
      return 'Sign-in screen ready';
    }
    if (line.contains('mmap failed')) return 'Dart memory mapping failed';
    if (line.contains('Timed out waiting for')) return 'Widget wait timed out';
    if (line.contains('EXCEPTION CAUGHT BY FLUTTER TEST')) {
      return 'Flutter test exception';
    }
    if (line.endsWith('E2E: dashboard visible')) {
      _signedIn = true;
      return 'Dashboard visible';
    }
    if (line.endsWith(': Some tests failed.')) {
      _failed = true;
      return 'Some tests failed.';
    }
    if (line.endsWith(': All tests passed!')) {
      _completed = _signedIn;
      return 'All tests passed!';
    }
    return null;
  }

  bool passed(int exitCode) => exitCode == 0 && _completed && !_failed;
}
