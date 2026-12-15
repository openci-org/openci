import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'ios_simulator.dart' show runSimulatorProcess;

/// A headless Android virtual device owned by this workflow.
class AndroidEmulator {
  AndroidEmulator._(this.id, this._process, this._avdHome, this._adbPath);

  /// The adb serial, suitable for Flutter's or Patrol's `--device` argument.
  final String id;

  late final AndroidEmulatorBle ble = AndroidEmulatorBle._(this);

  final Process _process;
  final Directory _avdHome;
  final String _adbPath;
  Future<void>? _disposal;

  /// Stops this emulator and removes its temporary AVD. Repeated calls are safe.
  Future<void> dispose() => _disposal ??= _removeAvd(_avdHome, _process)
      .onError<Object>((error, stack) {
        _disposal = null;
        Error.throwWithStackTrace(error, stack);
      });
}

/// Controls the Bluetooth adapter on a BLE-capable [AndroidEmulator].
class AndroidEmulatorBle {
  const AndroidEmulatorBle._(this._emulator);

  final AndroidEmulator _emulator;

  /// Turns Bluetooth on and waits for Android to report `STATE_ON`.
  Future<void> turnOn() => _setState('enable', 'STATE_ON');

  /// Turns Bluetooth off and waits for Android to report `STATE_OFF`.
  Future<void> turnOff() => _setState('disable', 'STATE_OFF');

  Future<void> _setState(String action, String state) async {
    await _shell(['pm', 'has-feature', 'android.hardware.bluetooth_le']);
    await _shell(['cmd', 'bluetooth_manager', action]);
    // Android's state wait can time out while the adapter is still switching.
    await _shell([
      'cmd',
      'bluetooth_manager',
      'wait-for-state:$state',
    ], maxAttempts: 3);
    stdout.writeln(
      'Bluetooth on Android emulator ${_emulator.id} reached $state.',
    );
  }

  Future<void> _shell(List<String> command, {int maxAttempts = 1}) async {
    final id = _emulator.id;
    final adbPath = _emulator._adbPath;
    final arguments = ['-s', id, 'shell', ...command];
    for (var attempt = 1; ; attempt++) {
      if (_emulator._disposal != null) {
        throw StateError('Android emulator $id is disposed.');
      }
      final result = await runSimulatorProcess(
        adbPath,
        arguments,
        timeout: const Duration(minutes: 1),
      );
      if (result.exitCode == 0) return;

      final message = '${result.stdout}\n${result.stderr}'.trim();
      if (attempt == maxAttempts ||
          result.exitCode != 255 ||
          !message.contains('${command.last}: Failed with status=-1')) {
        throw ProcessException(adbPath, arguments, message, result.exitCode);
      }
    }
  }
}

Future<AndroidEmulator> launchAndroidEmulator({
  required String device,
  required int memoryMiB,
  required int cores,
  required Duration bootTimeout,
  String? systemImage,
  String? sdkRoot,
}) async {
  if (device.trim().isEmpty) {
    throw ArgumentError.value(device, 'device', 'Must not be empty.');
  }
  if (bootTimeout <= Duration.zero) {
    throw ArgumentError.value(bootTimeout, 'bootTimeout', 'Must be positive.');
  }
  final sdk = p.absolute(sdkRoot ?? _defaultSdkRoot());
  final image = systemImage ?? _defaultSystemImage();
  final imagePath = image.split(';');
  if (imagePath.length != 4 ||
      imagePath.first != 'system-images' ||
      !imagePath.every(RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9._-]*$').hasMatch)) {
    throw ArgumentError.value(
      image,
      'systemImage',
      'Expected an Android SDK system image package ID.',
    );
  }

  final avdHome = await Directory.systemTemp.createTemp('openci-avd-');
  final name = p.basename(avdHome.path);
  final environment = {
    'ANDROID_HOME': sdk,
    'ANDROID_SDK_ROOT': sdk,
    'ANDROID_AVD_HOME': avdHome.path,
  };

  Future<void> runTool(String tool, List<String> args, Duration timeout) async {
    final executable = p.join(sdk, 'cmdline-tools', 'latest', 'bin', tool);
    final result = await runSimulatorProcess(
      executable,
      args,
      environment: environment,
      timeout: timeout,
    );
    if (result.exitCode != 0) {
      throw ProcessException(
        executable,
        args,
        '${result.stdout}\n${result.stderr}'.trim(),
        result.exitCode,
      );
    }
  }

  Process? process;
  ServerSocket? console;
  try {
    if (!await File(p.joinAll([sdk, ...imagePath, 'system.img'])).exists()) {
      stdout.writeln('Installing Android SDK image $image.');
      await runTool('sdkmanager', [image], const Duration(minutes: 15));
    }
    await runTool('avdmanager', [
      'create',
      'avd',
      '-n',
      name,
      '-k',
      image,
      '-d',
      device,
    ], const Duration(minutes: 1));

    // Let the emulator choose free ports and report its console port.
    console = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    stdout.writeln('Starting Android emulator $name ($device).');
    process = await Process.start(
      p.join(sdk, 'emulator', 'emulator'),
      [
        '-avd',
        name,
        '-report-console',
        'tcp:${console.port}',
        '-no-window',
        '-no-audio',
        '-no-boot-anim',
        '-no-snapshot',
        '-gpu',
        'swiftshader_indirect',
        '-memory',
        memoryMiB.toString(),
        '-cores',
        cores.toString(),
        '-no-metrics',
      ],
      environment: environment,
      mode: ProcessStartMode.inheritStdio,
    );
    final adbPath = p.join(sdk, 'platform-tools', 'adb');
    final id = await _waitForBoot(process, console, adbPath, bootTimeout);
    stdout.writeln('Android emulator $id is ready.');
    return AndroidEmulator._(id, process, avdHome, adbPath);
  } catch (_) {
    try {
      await _removeAvd(avdHome, process);
    } catch (cleanupError) {
      stderr.writeln('Could not remove Android emulator $name: $cleanupError');
    }
    rethrow;
  } finally {
    await console?.close();
  }
}

String _defaultSdkRoot() {
  final env = Platform.environment;
  for (final key in ['ANDROID_HOME', 'ANDROID_SDK_ROOT']) {
    final value = env[key];
    if (value != null && value.isNotEmpty) return value;
  }
  final home = env['HOME'];
  if (home != null) {
    if (Platform.isMacOS) return p.join(home, 'Library', 'Android', 'sdk');
    final sdk = p.join(home, 'Android', 'Sdk');
    if (Directory(sdk).existsSync()) return sdk;
  }
  return '/opt/android-sdk';
}

String _defaultSystemImage() {
  final abi = switch (Abi.current()) {
    Abi.linuxArm64 || Abi.macosArm64 => 'arm64-v8a',
    Abi.linuxX64 || Abi.macosX64 => 'x86_64',
    final host => throw UnsupportedError(
      'Unsupported Android emulator host: $host',
    ),
  };
  return 'system-images;android-35;google_apis;$abi';
}

Future<String> _waitForBoot(
  Process process,
  ServerSocket console,
  String adb,
  Duration timeout,
) async {
  final elapsed = Stopwatch()..start();
  final exited = process.exitCode.then<Never>(
    (code) => throw StateError(
      'Android emulator exited with code $code before finishing boot.',
    ),
  );
  Future<T> wait<T>(Future<T> action) => Future.any([action, exited]).timeout(
    timeout - elapsed.elapsed,
    onTimeout: () => throw TimeoutException(
      'Android emulator did not finish booting.',
      timeout,
    ),
  );

  final socket = await wait(console.first);
  final int? port;
  try {
    port = int.tryParse((await wait(utf8.decoder.bind(socket).join())).trim());
  } finally {
    socket.destroy();
  }
  if (port == null || port <= 0 || port >= 65535 || port.isOdd) {
    throw StateError(
      'Android emulator reported an invalid console port: $port',
    );
  }
  final id = 'emulator-$port';
  const maxProbeTime = Duration(seconds: 5);
  while (true) {
    final remaining = timeout - elapsed.elapsed;
    try {
      final result = await wait(
        runSimulatorProcess(
          adb,
          ['-s', id, 'shell', 'getprop', 'sys.boot_completed'],
          timeout: remaining < maxProbeTime ? remaining : maxProbeTime,
        ),
      );
      if (result.exitCode == 0 && (result.stdout as String).trim() == '1') {
        return id;
      }
    } on TimeoutException {
      // adb can stop responding briefly while Android boots.
      if (elapsed.elapsed >= timeout) rethrow;
    }
    await wait(Future<void>.delayed(const Duration(seconds: 2)));
  }
}

Future<void> _removeAvd(Directory avdHome, Process? process) async {
  if (process != null) {
    process.kill();
    try {
      await process.exitCode.timeout(const Duration(seconds: 10));
    } on TimeoutException {
      process.kill(ProcessSignal.sigkill);
      await process.exitCode.timeout(const Duration(seconds: 5));
    }
  }
  if (await avdHome.exists()) await avdHome.delete(recursive: true);
}
