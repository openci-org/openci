import 'dart:convert';
import 'dart:io';

// The test installs this executable under each Android SDK tool's name.
Future<void> main(List<String> args) async {
  final executable = File.fromUri(Platform.script);
  final tool = executable.uri.pathSegments.last;
  final sdk = tool == 'adb'
      ? executable.parent.parent.path
      : Platform.environment['ANDROID_HOME']!;
  final mode = File('$sdk/mode').readAsStringSync();
  void log(String event) {
    final line = jsonEncode({
      'event': event,
      'args': args,
      'home': Platform.environment['ANDROID_AVD_HOME'],
    });
    File('$sdk/events').writeAsStringSync('$line\n', mode: FileMode.append);
  }

  log(tool);
  switch (tool) {
    case 'sdkmanager':
      await File(
        '$sdk/${args.single.replaceAll(';', '/')}/system.img',
      ).create(recursive: true);
    case 'avdmanager':
      if (mode == 'bad-device') {
        stderr.write('Unknown device profile');
        exitCode = 1;
      }
    case 'emulator':
      if (mode == 'early-exit') {
        exitCode = 42;
        return;
      }
      final stop = ProcessSignal.sigterm.watch().first;
      final port = args[args.indexOf('-report-console') + 1].split(':').last;
      final socket = await Socket.connect(
        InternetAddress.loopbackIPv4,
        int.parse(port),
      );
      socket.write('5584');
      await socket.close();
      socket.destroy();
      await stop;
      log('stopped');
    case 'adb':
      if (args.last == 'android.hardware.bluetooth_le') {
        final supported = mode != 'no-ble';
        stdout.writeln(supported);
        exitCode = supported ? 0 : 1;
        return;
      }
      if (args.last == 'wait-for-state:STATE_OFF' &&
          (mode == 'slow-bluetooth' || mode == 'bluetooth-stays-on')) {
        if (mode == 'slow-bluetooth') {
          await File('$sdk/mode').writeAsString('ready');
        }
        stderr.writeln(
          'BluetoothShellCommand: ${args.last}: Failed with status=-1',
        );
        exitCode = 255;
        return;
      }
      if (args.last != 'sys.boot_completed') return;
      final marker = File('$sdk/first-probe');
      if (mode == 'never-ready' || !marker.existsSync()) {
        await marker.create();
        stdout.writeln('0');
      } else {
        stdout.write('1\r\n');
      }
  }
}
