import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../ios_simulator.dart' show runSimulatorProcess;

Future<void> recordAndroidTestVideo({
  required String device,
  required File destination,
  required Future<void> Function() runTests,
  String adb = 'adb',
}) async {
  await destination.parent.create(recursive: true);
  // Stage beside the destination so a failed pull cannot replace an earlier run.
  final staging = await destination.parent.createTemp('.openci-patrol-');
  final remote = '/sdcard/${p.basename(staging.path)}.mp4';
  final staged = File(p.join(staging.path, 'recording.mp4'));
  Future<ProcessResult> command(
    List<String> args, {
    Duration timeout = const Duration(seconds: 10),
  }) => runSimulatorProcess(adb, ['-s', device, ...args], timeout: timeout);

  Process? recorder;
  int? exitCode;
  try {
    final args = [
      '-s',
      device,
      'shell',
      '-tt',
      'screenrecord',
      '--time-limit',
      '0',
      remote,
    ];
    final process = recorder = await Process.start(adb, args);
    final exited = process.exitCode.then((code) => exitCode = code);
    const decoder = Utf8Decoder(allowMalformed: true);
    final diagnostics = Future.wait([
      process.stdout.transform(decoder).join(),
      process.stderr.transform(decoder).join(),
    ]);

    final starting = Stopwatch()..start();
    while ((await command(['shell', 'test', '-s', remote])).exitCode != 0) {
      if (exitCode != null) {
        throw ProcessException(
          adb,
          args,
          (await diagnostics).join().trim(),
          exitCode!,
        );
      }
      if (starting.elapsed >= const Duration(seconds: 15)) {
        throw TimeoutException('screenrecord did not start on $device.');
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }

    Future<void> saveVideo() async {
      final stoppedEarly = exitCode != null;
      if (!stoppedEarly) {
        // Ctrl+C on this remote PTY lets our screenrecord finalize its MP4.
        process.stdin.add([3]);
        await process.stdin.flush();
      }
      final code = await exited.timeout(const Duration(seconds: 15));
      if (code != 0) {
        throw ProcessException(
          adb,
          args,
          (await diagnostics).join().trim(),
          code,
        );
      }
      final pull = await command(
        ['pull', remote, staged.path],
        timeout: const Duration(minutes: 5),
      );
      if (pull.exitCode != 0) {
        throw ProcessException(
          adb,
          ['pull', remote],
          '${pull.stderr}',
          pull.exitCode,
        );
      }
      if (await staged.length() == 0) {
        throw StateError('screenrecord produced an empty MP4 on $device.');
      }
      await staged.rename(destination.path);
      if (stoppedEarly) {
        throw StateError(
          'screenrecord stopped early. Partial video saved to ${destination.path}.',
        );
      }
    }

    var testsPassed = false;
    try {
      await runTests();
      testsPassed = true;
    } finally {
      try {
        await saveVideo();
      } catch (error) {
        if (testsPassed) rethrow;
        stderr.writeln('Patrol video recording failed: $error');
      }
    }
  } finally {
    if (recorder != null) {
      if (exitCode == null) recorder.kill(ProcessSignal.sigkill);
      try {
        await recorder.stdin.close();
      } on IOException catch (error) {
        stderr.writeln('Could not close the adb input stream: $error');
      }
      try {
        final result = await command(['shell', 'rm', '-f', remote]);
        if (result.exitCode != 0) stderr.writeln(result.stderr);
      } catch (error) {
        stderr.writeln('Could not remove $remote from $device: $error');
      }
    }
    try {
      await staging.delete(recursive: true);
    } on FileSystemException catch (error) {
      stderr.writeln('Could not remove the video staging directory: $error');
    }
  }
}
