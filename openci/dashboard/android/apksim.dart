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
          'apps/dashboard/android/app/src/apksim/**',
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

  // Flutter omits dev-only plugins from the release registrant. Promote
  // integration_test only in this disposable checkout, never in shipped APKs.
  await ci.run('flutter pub get');
  await ci.run(
    'flutter pub add --offline \'integration_test:{"sdk":"flutter"}\'',
  );
  await ci.run(
    'flutter build apk --config-only --release --target-platform android-x64 -t $_target',
  );
  await ci.run(
    'bash ./gradlew --no-daemon --max-workers=2 --console=plain '
    '"-Dorg.gradle.jvmargs=-Xmx3500m -XX:MaxMetaspaceSize=1100m" '
    '-Papksim=true -Ptarget-platform=android-x64 -Pshrink=false '
    '-Ptarget="\$PWD/../$_target" '
    ':app:assembleRelease :app:assembleReleaseAndroidTest -x lintVitalRelease',
    workingDirectory: dashboard.android,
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
      'echo "$_sha256  android-cli" | sha256sum -c - && chmod 700 android-cli',
    );
    await _runTest(
      home,
      '${ci.workspacePath}/$dashboard/build/app/outputs/apk',
    );
  } finally {
    await home.delete(recursive: true);
  }
}

Future<void> _runTest(Directory home, String apkDir) async {
  Future<String> apksim(List<String> args) async {
    final result = await Process.run(
      '/usr/bin/time',
      [
        '-f',
        'apksim ${args.first}: elapsed=%es user=%Us system=%Ss maxRSS=%M KiB',
        '${home.path}/android-cli',
        '--no-metrics',
        'apksim',
        '--',
        ...args,
      ],
      includeParentEnvironment: false,
      environment: {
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
      },
    );
    final output = '${result.stdout}\n${result.stderr}';
    for (final line in output.split('\n')) {
      if (line.startsWith('INSTRUMENTATION_') ||
          line.startsWith('OK (') ||
          line.startsWith('apksim ') ||
          line.startsWith('droidsim ') ||
          line.startsWith('Tests run:') ||
          line.contains('FATAL EXCEPTION') ||
          line.startsWith('Error:')) {
        stdout.writeln(line);
      }
    }
    if (result.exitCode != 0) {
      throw StateError('apksim ${args.first} exited with ${result.exitCode}');
    }
    return output;
  }

  await apksim(['version']);
  for (final apk in [
    'release/app-release.apk',
    'androidTest/release/app-release-androidTest.apk',
  ]) {
    await apksim(['install', '--instance', 'dashboard', '$apkDir/$apk']);
  }
  final output = await apksim([
    'am',
    '--instance',
    'dashboard',
    'instrument',
    '-w',
    '-r',
    '--timeout',
    '90',
    '--audio',
    'null',
    '--renderer',
    'software',
    '-e',
    'class',
    'com.example.dashboard.DashboardTest',
    'org.openci.dashboard.prod.test/androidx.test.runner.AndroidJUnitRunner',
  ]);
  if (!startupPassed(output)) {
    throw StateError('Dashboard sign-in screen was not confirmed.');
  }
}

// am instrument can exit zero for a failed or empty test suite.
bool startupPassed(String output) {
  final lines = output.split('\n').map((line) => line.trim()).toSet();
  return lines.contains(
        'INSTRUMENTATION_STATUS: test=Dashboard shows the sign-in screen',
      ) &&
      lines.contains('INSTRUMENTATION_STATUS_CODE: 0') &&
      lines.contains('OK (1 test)') &&
      !lines.contains('FAILURES!!!');
}
