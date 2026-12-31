import 'dart:convert';
import 'dart:io';

// One command per Orchard exec connection. Keep arguments and credentials off
// the WebSocket URL and consume stdin to EOF before passing stdio to the child.
Future<void> main() async {
  try {
    // Synchronous reads leave the inherited descriptor blocking on macOS.
    final input = StringBuffer();
    while (true) {
      final line = stdin.readLineSync(encoding: utf8);
      if (line == null) break;
      input.writeln(line);
    }
    final request = jsonDecode(input.toString()) as Map<String, dynamic>;
    final argv = (request['argv'] as List).cast<String>();
    final child = await Process.start(
      argv.first,
      argv.sublist(1),
      workingDirectory: request['cwd'] as String?,
      environment: (request['environment'] as Map?)?.cast<String, String>(),
      mode: ProcessStartMode.inheritStdio,
    );
    exitCode = await child.exitCode;
  } catch (_) {
    // Parser and process exceptions can include the input or command line.
    stderr.writeln('Could not start Orchard step.');
    exitCode = 1;
  }
}
