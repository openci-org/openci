import 'dart:io';

import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

import '../android_emulator.dart' as android;
import '../secret.dart';
import 'create_patrol_env.dart';
import 'recording_upload.dart';

part 'stop_gradle_daemon.dart';

class PatrolTestResult {
  PatrolTestResult(List<String> urls) : previewUrls = List.unmodifiable(urls);

  final List<String> previewUrls;
  String? get previewUrl => previewUrls.firstOrNull;
}

class PatrolTestFailure extends ProcessException {
  PatrolTestFailure(ProcessException cause, this.result)
    : super(cause.executable, cause.arguments, cause.message, cause.errorCode);

  final PatrolTestResult result;
}

class PatrolCI {
  const PatrolCI(
    this._resolveDirectory, {
    @visibleForTesting
    Future<android.AndroidEmulator> Function() launchEmulator =
        android.launchAndroidEmulator,
    @visibleForTesting PatrolProcessRunner processRunner = runPatrolProcess,
    @visibleForTesting
    Future<List<String>> Function(Directory) uploadRecordings =
        uploadPatrolRecordings,
  }) : _launchEmulator = launchEmulator,
       _processRunner = processRunner,
       _uploadRecordings = uploadRecordings;

  final String Function(String? dir) _resolveDirectory;
  final Future<android.AndroidEmulator> Function() _launchEmulator;
  final PatrolProcessRunner _processRunner;
  final Future<List<String>> Function(Directory) _uploadRecordings;

  /// Builds the test APKs, runs them on a fresh Android emulator, and disposes it.
  Future<PatrolTestResult> runTest({
    String? dir,
    List<String> targets = const [],
    List<Secret> env = const [],
    bool captureVideo = false,
  }) async {
    await prepareApk(dir: dir, targets: targets, env: env);
    final emulator = await _launchEmulator();
    try {
      return await testWithoutBuilding(
        device: emulator.id,
        dir: dir,
        captureVideo: captureVideo,
      );
    } finally {
      await emulator.dispose();
    }
  }

  Future<void> prepareApk({
    String? dir,
    List<String> targets = const [],
    List<Secret> env = const [],
    bool stopGradleDaemon = true,
  }) async {
    final directory = _resolveDirectory(dir);
    await _runCli(
      'build',
      [
        'android',
        '--debug',
        '--emit-test-manifest',
        ..._targetArguments(targets),
      ],
      directory: directory,
      env: env,
    );

    if (stopGradleDaemon) {
      await _stopGradleDaemon(directory, _processRunner);
    }
  }

  Future<PatrolTestResult> testWithoutBuilding({
    required String device,
    String? dir,
    bool captureVideo = false,
  }) async {
    final directory = _resolveDirectory(dir);
    final args = ['--debug', ..._deviceArguments(device)];
    if (captureVideo) {
      final outputDir = await _createVideoOutputDirectory(directory);
      args.addAll([
        '--record-video',
        '--video-size',
        '540x960',
        '--video-output-dir',
        outputDir,
      ]);
      final recordings = Directory(p.join(directory, outputDir));
      try {
        await _runCli('test-without-building', args, directory: directory);
      } catch (error, stack) {
        List<String> urls = const [];
        try {
          urls = await _uploadRecordings(recordings);
        } catch (_) {
          stderr.writeln(
            'Failed to upload Patrol recordings after test failure.',
          );
        }
        if (error is ProcessException && urls.isNotEmpty) {
          Error.throwWithStackTrace(
            PatrolTestFailure(error, PatrolTestResult(urls)),
            stack,
          );
        }
        rethrow;
      }
      return PatrolTestResult(await _uploadRecordings(recordings));
    }
    await _runCli('test-without-building', args, directory: directory);
    return PatrolTestResult(const []);
  }

  Future<String> _createVideoOutputDirectory(String directory) async {
    final videos = Directory(p.join(directory, 'build', 'patrol-videos'));
    await videos.create(recursive: true);
    final output = await videos.createTemp('capture-');
    return p.relative(output.path, from: p.absolute(directory));
  }

  List<String> _deviceArguments(String device) {
    if (device.trim().isEmpty) {
      throw ArgumentError.value(device, 'device', 'Specify a test device.');
    }
    return ['--device', device];
  }

  List<String> _targetArguments(List<String> targets) {
    if (targets.any((target) => target.trim().isEmpty)) {
      throw ArgumentError.value(
        targets,
        'targets',
        'Targets must not be empty.',
      );
    }
    return [
      for (final target in targets) ...['--target', target],
    ];
  }

  Future<void> _runCli(
    String command,
    List<String> arguments, {
    required String directory,
    List<Secret> env = const [],
  }) async {
    await createPatrolEnv(directory, {
      for (final secret in env) secret.key: secret.value,
    });
    final cli = ['run', 'patrol_cli:main'];
    final code = await _processRunner(
      'dart',
      [
        ...cli,
        command,
        ...arguments,
      ],
      workingDirectory: directory,
    );
    if (code != 0) {
      // Additional arguments may contain credentials. Keep them out of errors.
      throw ProcessException(
        'dart',
        [...cli, command],
        'Patrol $command failed. See the command output above.',
        code,
      );
    }
  }
}

typedef PatrolProcessRunner =
    Future<int> Function(
      String executable,
      List<String> arguments, {
      required String workingDirectory,
    });

Future<int> runPatrolProcess(
  String executable,
  List<String> arguments, {
  required String workingDirectory,
}) async {
  final Process process;
  try {
    process = await Process.start(
      executable,
      arguments,
      workingDirectory: workingDirectory,
      mode: ProcessStartMode.inheritStdio,
    );
  } on ProcessException catch (error) {
    // Preserve the OS diagnostic without echoing potentially sensitive options.
    throw ProcessException(
      executable,
      const [],
      error.message,
      error.errorCode,
    );
  }
  return process.exitCode;
}
