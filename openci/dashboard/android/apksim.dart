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
    ciTriggers: [
      CITrigger.pullRequest(
        branch: '*',
        triggerPaths: [
          'apps/dashboard/integration_test/**',
          'apps/dashboard/android/app/build.gradle.kts',
          'openci/dashboard/android/apksim.dart',
          '**/pubspec.yaml',
          'pubspec.yaml',
          'pubspec.lock',
          '.fvmrc',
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

  // Impeller crashes in Mesa's libgallium on the Linux guest. Release builds
  // ignore engine flags in launch intents, so select Skia for this APK only.
  final manifest = File(
    '${ci.workspacePath}/$dashboard/android/app/src/release/AndroidManifest.xml',
  );
  await manifest.create(recursive: true, exclusive: true);
  try {
    await manifest.writeAsString('''
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
  <application>
    <meta-data android:name="io.flutter.embedding.android.EnableImpeller" android:value="false" />
  </application>
</manifest>
''');
    // Keep Sentry disabled and avoid its Platform.environment fallback, which
    // can crash Dart during startup under apksim.
    await ci.run(
      'GRADLE_OPTS="-Dorg.gradle.workers.max=2 -Dorg.gradle.jvmargs=-Xmx3500m '
      '-Dorg.gradle.daemon=false" '
      'flutter build apk --release --target-platform android-x64 -t $_target '
      '--dart-define=INTEGRATION_TEST_SHOULD_REPORT_RESULTS_TO_NATIVE=false '
      '--dart-define=SENTRY_DSN= --dart-define=SENTRY_ENVIRONMENT=apksim '
      '--dart-define=SENTRY_RELEASE=dashboard-e2e --dart-define=SENTRY_DIST=1',
    );
  } finally {
    await manifest.delete();
  }

  // Flutter needs EGL even with apksim's software renderer.
  await ci.run(
    'sudo -n apt-get -o Acquire::Retries=2 -qq update && '
    'sudo -n env DEBIAN_FRONTEND=noninteractive apt-get -o Acquire::Retries=2 '
    '-y -qq --no-install-recommends install libegl1 libgles2 libegl-mesa0 '
    'libgl1-mesa-dri time',
  );
  final home = await Directory('/tmp').createTemp('dashboard-apksim-');
  try {
    await ci.run(
      'cd "${home.path}" && curl -fsSL --retry 3 $_cli -o android-cli && '
      'echo "$_sha256  android-cli" | sha256sum -c - && chmod 700 android-cli && '
      // Download the runtime before measuring the test.
      r'env -i HOME="$PWD" PATH="$PATH" ANDROID_CLI_APKSIM=1 '
      './android-cli --no-metrics apksim -- version',
    );
    await _runTest(
      home,
      '${ci.workspacePath}/$dashboard/build/app/outputs/flutter-apk/app-release.apk',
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
  // The adbd subcommand does not accept --renderer.
  final sim = await Process.start(
    '/usr/bin/time',
    [
      '-f',
      'apksim elapsed=%es user=%Us system=%Ss maxRSS=%M KiB',
      cli,
      ...args,
      apk,
      '--instance',
      'dashboard',
      '--headless',
      '--fresh',
      '--renderer',
      'software',
      '--audio',
      'null',
      '--timeout',
      '120',
    ],
    includeParentEnvironment: false,
    environment: env,
  );

  final output = stdout.addStream(sim.stdout);
  final log = StringBuffer();
  final diagnostics = RegExp(
    r' I flutter |^apksim |Fatal signal|FATAL EXCEPTION|E AndroidRuntime|no host EGL|^\s*#0',
  );
  final lines = sim.stderr
      .transform(const Utf8Decoder(allowMalformed: true))
      .transform(const LineSplitter());
  await for (final line in lines) {
    if (diagnostics.hasMatch(line)) {
      stderr.writeln(line);
      log.writeln(line);
    }
    // Flutter keeps the activity open after reporting the test result.
    if (line.endsWith(': All tests passed!') ||
        line.endsWith(': Some tests failed.')) {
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
  if (status != 0 || !startupPassed(log.toString())) {
    throw StateError(
      'Dashboard sign-in screen was not confirmed (apksim exit $status).',
    );
  }
}

bool startupPassed(String log) {
  final lines = log.split('\n');
  return lines.any(
        (line) => line.endsWith(': Dashboard shows the sign-in screen'),
      ) &&
      lines.any((line) => line.endsWith(': All tests passed!')) &&
      !log.contains('Some tests failed.') &&
      !log.contains('Fatal signal') &&
      !log.contains('FATAL EXCEPTION');
}
