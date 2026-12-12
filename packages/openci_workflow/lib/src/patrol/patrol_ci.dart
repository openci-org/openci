import 'dart:io';

import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

import '../android_emulator.dart' as android;
import '../secret.dart';
import 'create_patrol_env.dart';
import 'recording_diagnostics.dart';
import 'recording_upload.dart';

part 'patrol_test_result.dart';
part 'stop_gradle_daemon.dart';
part 'test_without_building.dart';

class PatrolCI {
  const PatrolCI(
    this._resolveDirectory, {
    required Future<android.AndroidEmulator> Function() launchEmulator,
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
  }) => _testWithoutBuilding(
    directory: _resolveDirectory(dir),
    device: device,
    captureVideo: captureVideo,
  );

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
        'Patrol $command failed (exit $code). See the command output above.',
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
