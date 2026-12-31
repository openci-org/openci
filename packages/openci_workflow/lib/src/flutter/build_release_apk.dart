import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../apk_builder.dart';
import '../cache/cache_client.dart';
import '../cache/lightning_helper.dart';
import '../define_file.dart';
import '../machine_type.dart';
import '../open_ci.dart';
import '../workflow_context.dart';
import 'flutter_version.dart';

Future<void> buildReleaseApk(
  OpenCI ci, {
  required String project,
  required String? flavor,
  required Map<String, String> dartDefines,
  required String? buildNumber,
  required bool arm64Only,
  String flutter = 'flutter',
  String runnerBuilder = '/opt/openci/bin/build-apk',
  Map<String, String>? environment,
}) async {
  final env = environment ?? Platform.environment;
  final timer = Stopwatch()..start();
  final defines = dartDefines.isEmpty
      ? null
      : await createDefineFile(dartDefines);
  try {
    final client = CacheClient.fromEnvironment(environment: env);
    if (ci.machine != MachineType.macOsLatest &&
        ci.flutterVersion == FlutterVersion.v3_50_3 &&
        env['ANDROID_HOME']?.isNotEmpty == true &&
        client != null &&
        _isPullRequest(ci)) {
      final metadata = jsonEncode({
        'workspace': p.absolute(ci.workspacePath),
        'flutterVersion': ci.flutterVersion!.value,
        'flavor': flavor,
        'buildNumber': buildNumber,
        'arm64Only': arm64Only,
        'definesFile': defines?.absolute.path,
      });
      final built = await withLightningHelper(
        client: client,
        installed: runnerBuilder,
        sha256: env['OPENCI_LIGHTNING_SHA256'],
        run: (path) => runApkBuilder(
          path,
          ['release-v1', metadata],
          project: project,
          environment: environment,
        ),
      );
      if (built) {
        final suffix = flavor == null ? '' : '-${flavor.toLowerCase()}';
        final apk = File(
          '$project/build/app/outputs/flutter-apk/app$suffix-release.apk',
        );
        if (!await apk.exists()) {
          throw StateError('Runner did not produce a release APK.');
        }
        stdout.writeln('APK cache | APK ready ${timer.elapsedMilliseconds} ms');
        return;
      }
      stdout.writeln('APK cache | runner unavailable, using Gradle');
    }

    // Keep defines out of the logged command. ci.run exits on failure and
    // would skip cleanup, so wait for Flutter directly.
    final process = await Process.start(
      flutter,
      [
        'build',
        'apk',
        '--release',
        if (arm64Only) ...['--target-platform', 'android-arm64'],
        if (flavor != null) ...['--flavor', flavor],
        if (buildNumber != null) '--build-number=$buildNumber',
        if (defines != null) '--dart-define-from-file=${defines.path}',
      ],
      workingDirectory: project,
      environment: environment,
      mode: ProcessStartMode.inheritStdio,
    );
    final status = await process.exitCode;
    if (status != 0) {
      throw StateError('Flutter APK build failed (exit $status).');
    }
  } finally {
    await defines?.delete();
  }
}

bool _isPullRequest(OpenCI ci) {
  try {
    return ci.context is PullRequestContext;
  } on StateError {
    // Older executors may omit the workflow context.
    return false;
  }
}
