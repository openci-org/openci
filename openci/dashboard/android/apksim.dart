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

  await ci.run(
    'GRADLE_OPTS="-Dorg.gradle.workers.max=2 -Dorg.gradle.jvmargs=-Xmx3500m '
    '-Dorg.gradle.daemon=false" '
    'flutter build apk --release --target-platform android-x64 -t $_target '
    '--dart-define=INTEGRATION_TEST_SHOULD_REPORT_RESULTS_TO_NATIVE=false',
  );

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
  final sdk = Platform.environment['ANDROID_HOME'] ?? '/opt/android-sdk';
  final result = await Process.run(
    'timeout',
    [
      '--kill-after=10s',
      '120s',
      '/usr/bin/time',
      '-f',
      'apksim elapsed=%es user=%Us system=%Ss maxRSS=%M KiB',
      'sh',
      '-ec',
      r'''
adb start-server
./android-cli --no-metrics apksim -- adbd --port 5575 --instance dashboard --headless &
pid=$!
trap 'kill "$pid" 2>/dev/null || true; wait "$pid" || true' EXIT
adb wait-for-device
test "$(adb shell getprop ro.hardware)" = droidsim
adb install -t "$1"
adb shell am start -n org.openci.dashboard.prod/com.example.dashboard.MainActivity
while true; do
  log=$(adb shell logcat -d)
  case "$log" in
    *"All tests passed!"*|*"Some tests failed."*|*"Fatal signal"*)
      printf '%s\n' "$log"
      break ;;
  esac
  sleep 0.5
done
''',
      'dashboard-apksim',
      apk,
    ],
    workingDirectory: home.path,
    includeParentEnvironment: false,
    environment: {
      'HOME': home.path,
      'PATH': '$sdk/platform-tools:${Platform.environment['PATH']}',
      'LANG': 'C.UTF-8',
      'ANDROID_SERIAL': 'emulator-5574',
      'ANDROID_CLI_APKSIM': '1',
      'ANDROID_CLI_DISABLE_ANALYTICS': '1',
      'CI': 'true',
      'XDG_RUNTIME_DIR': home.path,
      'EGL_PLATFORM': 'surfaceless',
      'LIBGL_ALWAYS_SOFTWARE': '1',
      'LP_NUM_THREADS': '2',
    },
  );
  stderr.write(result.stderr);
  if (result.exitCode != 0) {
    throw StateError('apksim exited with ${result.exitCode}');
  }
  final log = result.stdout as String;
  for (final line in log.split('\n')) {
    if (line.contains(' I flutter : ') || line.contains('Fatal signal')) {
      stdout.writeln(line);
    }
  }
  if (!startupPassed(log)) {
    throw StateError('Dashboard sign-in screen was not confirmed.');
  }
}

// am start only reports whether Android accepted the launch request.
bool startupPassed(String log) {
  final lines = log.split('\n');
  return lines.any(
        (line) => line.endsWith(': Dashboard shows the sign-in screen'),
      ) &&
      lines.any((line) => line.endsWith(': All tests passed!')) &&
      !log.contains('Some tests failed.') &&
      !log.contains('Fatal signal');
}
