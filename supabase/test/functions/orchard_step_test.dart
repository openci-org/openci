import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

Future<ProcessResult> runStep(String input) async {
  final process = await Process.start(Platform.resolvedExecutable, [
    'functions/build-worker/orchard_step.dart',
  ]);
  final output = process.stdout.transform(utf8.decoder).join();
  final errors = process.stderr.transform(utf8.decoder).join();
  process.stdin.add(utf8.encode(input));
  await process.stdin.close();
  return ProcessResult(
    process.pid,
    await process.exitCode,
    await output,
    await errors,
  );
}

void main() {
  test(
    'forwards literal arguments, cwd, environment, pipes and exit code',
    () async {
      final dir = await Directory.systemTemp.createTemp('orchard step ');
      addTearDown(() => dir.delete(recursive: true));
      await File('${dir.path}/child.dart').writeAsString('''
import 'dart:io';
void main(List<String> args) {
  if (stdin.readByteSync() != -1) exit(2);
  stdout.write(args.single);
  stderr.write(Platform.environment['TEST_VALUE']);
  exitCode = 17;
}
''');
      const literal = r'a "$HOME" ; $(echo expanded) *';
      const value = '日本語\nsecond line';
      final result = await runStep(
        jsonEncode({
          'argv': [Platform.resolvedExecutable, 'child.dart', literal],
          'cwd': dir.path,
          'environment': {'TEST_VALUE': value},
        }),
      );
      expect(result.exitCode, 17, reason: result.stderr as String);
      expect(result.stdout, literal);
      expect(result.stderr, value);
    },
  );

  test('rejects extra input and launch failures without printing it', () async {
    for (final input in [
      '{"argv":["/usr/bin/true"]} {"value":"confidential"}',
      '{"argv":["/missing/confidential","confidential"]}',
    ]) {
      final result = await runStep(input);
      expect(result.exitCode, 1);
      expect(result.stdout, isEmpty);
      expect(result.stderr, 'Could not start Orchard step.\n');
    }
  });
}
