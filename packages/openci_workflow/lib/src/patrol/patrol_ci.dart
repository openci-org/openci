import 'dart:convert';
import 'dart:io';

import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

import '../secret.dart';
import 'recording_upload.dart';
import 'virtual_ble_patrol.dart';

class PatrolCI {
  const PatrolCI(
    this._resolveDirectory, {
    @visibleForTesting PatrolProcessRunner processRunner = runPatrolProcess,
    @visibleForTesting
    Future<void> Function(Directory) uploadRecordings = uploadPatrolRecordings,
  }) : _processRunner = processRunner,
       _uploadRecordings = uploadRecordings;

  final String Function(String? dir) _resolveDirectory;
  final PatrolProcessRunner _processRunner;
  final Future<void> Function(Directory) _uploadRecordings;

  /// Builds the Android debug app and test APKs with a Patrol test manifest.
  /// Stops Gradle after a successful build to free memory for the emulator.
  /// Set [stopGradleDaemon] to false to reuse the daemon for later builds.
  Future<void> prepareApk({
    String? dir,
    List<String> targets = const [],
    bool stopGradleDaemon = true,
  }) async {
    final directory = _resolveDirectory(dir);
    await _runCli('build', [
      'android',
      '--debug',
      '--emit-test-manifest',
      ..._targetArguments(targets),
    ], directory: directory);

    if (stopGradleDaemon) {
      final android = p.absolute(directory, 'android');
      final wrapper = p.join(
        android,
        Platform.isWindows ? 'gradlew.bat' : 'gradlew',
      );
      const arguments = ['--stop'];
      final code = await _processRunner(
        wrapper,
        arguments,
        workingDirectory: android,
      );
      if (code != 0) {
        throw ProcessException(
          wrapper,
          arguments,
          'Failed to stop Gradle daemons.',
          code,
        );
      }
    }
  }

  Future<void> testWithoutBuilding({
    required String device,
    String? dir,
    bool captureVideo = false,
  }) async {
    final directory = _resolveDirectory(dir);
    final args = ['--debug', ..._deviceArguments(device)];
    if (captureVideo) {
      final outputDir = await _createVideoOutputDirectory(directory);
      args.addAll(['--record-video', '--video-output-dir', outputDir]);
      final recordings = Directory(p.join(directory, outputDir));
      try {
        await _runCli('test-without-building', args, directory: directory);
      } catch (_) {
        try {
          await _uploadRecordings(recordings);
        } catch (_) {
          stderr.writeln(
            'Failed to upload Patrol recordings after test failure.',
          );
        }
        rethrow;
      }
      await _uploadRecordings(recordings);
      return;
    }
    await _runCli('test-without-building', args, directory: directory);
  }

  /// Builds one Debug iOS app, then runs [target] on two fresh simulators.
  ///
  /// Each app receives its peer URL in tmp/openci-virtual-ble.json. B publishes
  /// first. Both Patrol runs must succeed and both apps must publish to GATT.
  /// The returned directory holds per-device logs and XCTest result bundles.
  /// If supplied, [resultJsonFile] in each app's tmp directory is required and
  /// copied to A.json or B.json before the simulators are deleted.
  Future<Directory> testWithVirtualBle({
    String? dir,
    required String target,
    required String bundleId,
    required String serviceUuid,
    required String characteristicUuid,
    String? resultJsonFile,
    String pythonExecutable = 'python3.13',
  }) async {
    if (target.trim().isEmpty || bundleId.trim().isEmpty) {
      throw ArgumentError('Specify a Patrol target and iOS bundle identifier.');
    }
    if (resultJsonFile != null &&
        (resultJsonFile.contains('/') || !resultJsonFile.endsWith('.json'))) {
      throw ArgumentError.value(
        resultJsonFile,
        'resultJsonFile',
        'Expected a JSON file name',
      );
    }
    final directory = _resolveDirectory(dir);
    await _runCli('build', [
      'ios',
      '--simulator',
      '--emit-test-manifest',
      '--target',
      target,
    ], directory: directory);
    return runVirtualBlePatrol(
      directory: Directory(directory).absolute,
      bundleId: bundleId,
      serviceUuid: serviceUuid,
      characteristicUuid: characteristicUuid,
      resultJsonFile: resultJsonFile,
      pythonExecutable: pythonExecutable,
    );
  }

  Future<void> test({
    required String device,
    String? dir,
    List<String> targets = const [],
    List<Secret> env = const [],
    bool verbose = false,
    List<String> additionalArguments = const [],
  }) async {
    final deviceArguments = _deviceArguments(device);
    final targetArguments = _targetArguments(targets);
    final values = <String, String>{};
    for (final secret in env) {
      final value = secret.value;
      if (value.isEmpty) {
        throw StateError("Secret '${secret.key}' is empty.");
      }
      values[secret.key] = value;
    }
    Directory? temp;
    try {
      File? defines;
      if (values.isNotEmpty) {
        temp = await Directory.systemTemp.createTemp('openci-patrol-');
        defines = File.fromUri(temp.uri.resolve('defines.json'));
        await defines.writeAsString(jsonEncode(values));
      }
      await _runCli(
        'test',
        [
          ...deviceArguments,
          ...targetArguments,
          if (defines != null)
            '--dart-define-from-file=${defines.absolute.path}',
          ...additionalArguments,
        ],
        directory: _resolveDirectory(dir),
        verbose: verbose,
      );
    } finally {
      await temp?.delete(recursive: true);
    }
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
    bool verbose = false,
  }) async {
    final cli = ['run', 'patrol_cli:main'];
    final code = await _processRunner(
      'dart',
      [...cli, if (verbose) '--verbose', command, ...arguments],
      workingDirectory: directory,
    );
    if (code != 0) {
      // Additional arguments may contain credentials. Keep them out of errors.
      final operation = command == 'test' ? 'tests' : command;
      throw ProcessException(
        'dart',
        [...cli, command],
        'Patrol $operation failed. See the command output above.',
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
