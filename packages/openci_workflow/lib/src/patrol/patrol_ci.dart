import 'dart:convert';
import 'dart:io';

import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

import '../android_gradle_heap.dart';
import '../secret.dart';
import 'virtual_ble_patrol.dart';

class PatrolCI {
  const PatrolCI(
    this._resolveDirectory, {
    bool useLinuxGradleHeap = false,
    @visibleForTesting PatrolProcessRunner? processRunner,
  }) : _processRunner = processRunner ?? runPatrolProcess,
       _androidProcessRunner =
           processRunner ??
           (useLinuxGradleHeap ? _runLinuxAndroidPatrol : runPatrolProcess);

  final String Function(String? dir) _resolveDirectory;
  final PatrolProcessRunner _processRunner;
  final PatrolProcessRunner _androidProcessRunner;

  /// Builds the Android debug app and test APKs with a Patrol test manifest.
  /// Stops Gradle after a successful build to free memory for the emulator.
  /// Set [stopGradleDaemon] to false to reuse the daemon for later builds.
  Future<void> prepareApk({
    String? dir,
    List<String> targets = const [],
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
      androidBuild: true,
    );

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

  /// Runs the debug tests built by [prepareApk] on [device].
  /// Use the same project directory for both steps.
  Future<void> testWithoutBuilding({
    required String device,
    String? dir,
  }) async {
    await _runCli('test-without-building', [
      '--debug',
      ..._deviceArguments(device),
    ], directory: _resolveDirectory(dir));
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
        androidBuild: true,
      );
    } finally {
      await temp?.delete(recursive: true);
    }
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
    bool androidBuild = false,
  }) async {
    final cli = ['run', 'patrol_cli:main'];
    final args = [...cli, if (verbose) '--verbose', command, ...arguments];
    final run = androidBuild ? _androidProcessRunner : _processRunner;
    final code = await run('dart', args, workingDirectory: directory);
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

Future<int> _runLinuxAndroidPatrol(
  String executable,
  List<String> arguments, {
  required String workingDirectory,
}) => withLinuxGradleHeap(
  workingDirectory,
  (environment) => runPatrolProcess(
    executable,
    arguments,
    workingDirectory: workingDirectory,
    environment: environment,
  ),
);

Future<int> runPatrolProcess(
  String executable,
  List<String> arguments, {
  required String workingDirectory,
  Map<String, String>? environment,
}) async {
  final Process process;
  try {
    process = await Process.start(
      executable,
      arguments,
      workingDirectory: workingDirectory,
      environment: environment,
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
