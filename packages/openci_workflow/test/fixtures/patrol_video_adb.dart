import 'dart:io';

// The temporary directory holding this fake adb doubles as its device storage.
Future<void> main(List<String> arguments) async {
  final directory = File.fromUri(Platform.script).parent;
  File deviceFile(String remote) =>
      File.fromUri(directory.uri.resolve(Uri.parse(remote).pathSegments.last));
  final mode = File.fromUri(directory.uri.resolve('mode')).readAsStringSync();
  switch (arguments) {
    case [
      '-s',
      'emulator-5580',
      'shell',
      '-tt',
      'screenrecord',
      '--time-limit',
      '0',
      final remote,
    ]:
      if (mode == 'start-error') {
        stderr.writeln('encoder unavailable');
        exitCode = 17;
        return;
      }
      if (mode == 'stopped-early') {
        await deviceFile(remote).writeAsString('partial recording');
        return;
      }
      await deviceFile(remote).writeAsString('unfinalized');
      if (!(await stdin.first).contains(3)) throw StateError('Expected Ctrl+C');
      await deviceFile(remote).writeAsString('finalized recording');
    case ['-s', 'emulator-5580', 'shell', 'test', '-s', final remote]:
      exitCode = deviceFile(remote).existsSync() ? 0 : 1;
    case ['-s', 'emulator-5580', 'pull', final remote, final local]:
      if (mode == 'pull-error') {
        await File(local).writeAsString('partial transfer');
        stderr.writeln('device disconnected');
        exitCode = 19;
      } else {
        await deviceFile(remote).copy(local);
      }
    case ['-s', 'emulator-5580', 'shell', 'rm', '-f', final remote]:
      if (await deviceFile(remote).exists()) await deviceFile(remote).delete();
    default:
      throw StateError('Unexpected adb arguments: $arguments');
  }
}
