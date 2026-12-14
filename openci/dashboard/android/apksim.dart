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
    workflowName: 'Dashboard release via apksim ADB',
    machine: MachineType.linuxMedium,
    flutterVersion: FlutterVersion.v3_50_3,
    currentWorkingDirectory: dashboard,
    ciTriggers: [
      CITrigger.push(branch: 'experiment/dashboard-adb-skia-tfso9e'),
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

  // Keep Sentry disabled and avoid its Platform.environment fallback, which
  // can crash Dart during startup under apksim.
  const build =
      'GRADLE_OPTS="-Dorg.gradle.workers.max=2 -Dorg.gradle.jvmargs=-Xmx3500m '
      '-Dorg.gradle.daemon=false" '
      'flutter build apk --release --target-platform android-x64 -t $_target '
      '--dart-define=INTEGRATION_TEST_SHOULD_REPORT_RESULTS_TO_NATIVE=false '
      '--dart-define=SENTRY_DSN= --dart-define=SENTRY_ENVIRONMENT=apksim '
      '--dart-define=SENTRY_RELEASE=dashboard-e2e --dart-define=SENTRY_DIST=1';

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
    await ci.run(build);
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
    final apk =
        '${ci.workspacePath}/$dashboard/build/app/outputs/flutter-apk/app-release.apk';
    final first = await _probeAdb(home, apk, 'skia1', 5575);
    final second = await _probeAdb(home, apk, 'skia2', 5577);
    if (first != _Outcome.skia || second != _Outcome.skia) {
      stdout.writeln('Checking direct launch of the same Skia APK.');
      await _runTest(home, apk);
      throw StateError('Could not confirm both Skia adb runs.');
    }

    // Control run: same Sentry defines and code, with the temporary manifest gone.
    stdout.writeln(
      'Both Skia adb runs passed. Rebuilding with Flutter defaults.',
    );
    await ci.run(build);
    final control = await _probeAdb(home, apk, 'default', 5579);
    if (control != _Outcome.impellerCrash && control != _Outcome.impellerPass) {
      throw StateError('Inconclusive control result: $control');
    }
    stdout.writeln('ADB comparison: Skia passed twice, default=$control');
  } finally {
    await home.delete(recursive: true);
  }
}

enum _Outcome { skia, impellerPass, impellerCrash, unknown }

// Keep each adb run separate so a stale logcat cannot satisfy a later trial.
Future<_Outcome> _probeAdb(
  Directory home,
  String apk,
  String name,
  int port,
) async {
  final dir = await home.createTemp('adb-');
  await Link('${dir.path}/.android').create('${home.path}/.android');
  final sdk = Platform.environment['ANDROID_HOME'] ?? '/opt/android-sdk';
  final env = {
    'HOME': dir.path,
    'PATH': '$sdk/platform-tools:${Platform.environment['PATH']}',
    'LANG': 'C.UTF-8',
    'ANDROID_CLI_APKSIM': '1',
    'ANDROID_CLI_DISABLE_ANALYTICS': '1',
    'CI': 'true',
    'XDG_RUNTIME_DIR': dir.path,
    'EGL_PLATFORM': 'surfaceless',
    'LIBGL_ALWAYS_SOFTWARE': '1',
    'LP_NUM_THREADS': '2',
  };
  final serial = 'emulator-${port - 1}';
  Future<String> adb(List<String> args) async {
    final r = await Process.run(
      'timeout',
      ['-k', '3s', '20s', 'adb', '-s', serial, ...args],
      environment: env,
      includeParentEnvironment: false,
      stdoutEncoding: const Utf8Codec(allowMalformed: true),
      stderrEncoding: const Utf8Codec(allowMalformed: true),
    );
    final output = '${r.stdout}\n${r.stderr}'.trim();
    if (r.exitCode != 0) {
      throw StateError('adb ${args.first} exited ${r.exitCode}: $output');
    }
    return output;
  }

  stdout.writeln('[$name] adb device=$serial');
  await adb(['start-server']);
  final elapsed = Stopwatch()..start();
  final daemon = await Process.start(
    '${home.path}/android-cli',
    [
      '--no-metrics',
      'apksim',
      '--',
      'adbd',
      '--port',
      '$port',
      '--instance',
      name,
      '--headless',
    ],
    environment: env,
    includeParentEnvironment: false,
  );
  final messages = StringBuffer();
  Future<void> read(Stream<List<int>> stream) => stream
      .transform(const Utf8Decoder(allowMalformed: true))
      .transform(const LineSplitter())
      .forEach(messages.writeln);
  final drain = Future.wait([read(daemon.stdout), read(daemon.stderr)]);
  var log = '';
  var started = false;
  try {
    await adb(['wait-for-device']);
    final hw = await adb(['shell', 'getprop', 'ro.hardware']);
    if (hw != 'droidsim') throw StateError('Unrecognized device: $hw');
    stdout.writeln('[$name] connected to $hw');
    final install = await adb(['install', '-t', apk]);
    if (!install.contains('Success')) throw StateError(install);
    stdout.writeln('[$name] installed release APK');
    final launch = await adb([
      'shell',
      'am',
      'start',
      '-n',
      'org.openci.dashboard.prod/com.example.dashboard.MainActivity',
    ]);
    stdout.writeln('[$name] $launch');
    started = launch.contains('Starting:');
    while (elapsed.elapsed < const Duration(seconds: 55)) {
      log = await adb(['shell', 'logcat', '-d']);
      if (log.contains('All tests passed!') ||
          log.contains('Some tests failed.') ||
          log.contains('Fatal signal') ||
          messages.toString().contains('exited with status')) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  } catch (e) {
    stderr.writeln('[$name] $e');
  } finally {
    elapsed.stop();
    daemon.kill();
    await daemon.exitCode.timeout(
      const Duration(seconds: 6),
      onTimeout: () {
        daemon.kill(ProcessSignal.sigkill);
        return daemon.exitCode;
      },
    );
    await drain;
  }

  final files = Directory('${dir.path}/.apksim/logs');
  final text = StringBuffer(log)
    ..writeln()
    ..writeln(messages);
  if (files.existsSync()) {
    for (final file in files.listSync().whereType<File>()) {
      if (file.path.endsWith('.log')) {
        text.writeln(
          utf8.decode(await file.readAsBytes(), allowMalformed: true),
        );
      }
    }
  }
  final diagnostics = text.toString();
  final interesting = RegExp(
    r'^droidsim|^DROIDSIM-RUN (renderer|exit|crash|resumed)|Impeller|Dashboard shows|All tests passed!|Some tests failed|SIGSEGV|Fatal signal|FATAL EXCEPTION|libgallium|no host EGL|^\s*#0[0-3] pc|E AndroidRuntime|cannot open|failed to load',
    caseSensitive: false,
  );
  for (final line
      in diagnostics.split('\n').toSet().where(interesting.hasMatch).take(44)) {
    stdout.writeln('[$name] $line');
  }
  final optOut = diagnostics.contains('Impeller opt-out deprecated');
  final passed =
      started &&
      startupPassed(log) &&
      startupPassed(diagnostics) &&
      !RegExp(r'exited with status [1-9]').hasMatch(diagnostics);
  stdout.writeln(
    '[$name] optOut=$optOut passed=$passed elapsedMs=${elapsed.elapsedMilliseconds}',
  );
  if (passed && optOut) return _Outcome.skia;
  if (diagnostics.contains('Using the Impeller rendering backend')) {
    if (passed) return _Outcome.impellerPass;
    if (diagnostics.contains('SIGSEGV') && diagnostics.contains('libgallium')) {
      return _Outcome.impellerCrash;
    }
  }
  return _Outcome.unknown;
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
