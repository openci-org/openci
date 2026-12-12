import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../ios_simulator.dart' show SimulatorProcessRunner, runSimulatorProcess;

// Patrol removes the device copy after a successful pull. Check for leftovers
// before the emulator is disposed, without printing test names or raw adb logs.
Future<String> recordingDiagnostics(
  Directory recordings,
  String device, {
  SimulatorProcessRunner run = runSimulatorProcess,
}) async {
  const missing = 'No local Patrol MP4.';
  try {
    await for (final file in recordings.list(
      recursive: true,
      followLinks: false,
    )) {
      if (file is File && file.path.toLowerCase().endsWith('.mp4')) {
        return 'Local Patrol MP4 found (${await file.length()} bytes), but no preview URL was returned.';
      }
    }
    if (!device.startsWith('emulator-')) return missing;

    final result = await run('adb', [
      '-s',
      device,
      'shell',
      "find /sdcard/ -maxdepth 1 -type f -name 'patrol_*.mp4' -exec stat -c %s {} +",
    ], timeout: const Duration(seconds: 5));
    if (result.exitCode != 0) {
      final reason = switch (result.stderr) {
        String s when s.contains('device offline') => 'device offline',
        String s when s.contains("device '$device' not found") =>
          'device not found',
        _ => 'exit ${result.exitCode}',
      };
      return '$missing adb recording check failed ($reason).';
    }
    final sizes = const LineSplitter()
        .convert(result.stdout as String)
        .map(int.parse);
    if (sizes.isEmpty) return '$missing No Patrol MP4 found on the emulator.';
    return '$missing Emulator Patrol MP4 sizes (bytes): ${sizes.join(', ')}.';
  } on ProcessException {
    return '$missing Could not start adb to check the emulator.';
  } on TimeoutException {
    return '$missing adb recording check timed out.';
  } on Exception {
    return 'Could not inspect Patrol recordings.';
  }
}
