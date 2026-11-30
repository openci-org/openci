import 'dart:io';

/// Run from the Dashboard package in a disposable Linux checkout.
Future<void> main(List<String> arguments) async {
  if (arguments.isNotEmpty &&
      !(arguments.length == 1 && arguments.single == '--update-goldens')) {
    throw ArgumentError('Expected only --update-goldens');
  }
  final config = File('lib/firebase_options.dart');
  final needsFixture = !await config.exists();
  if (needsFixture) {
    await File('test/fixtures/golden_firebase_options.dart').copy(config.path);
  }
  try {
    final process = await Process.start('flutter', [
      'test',
      '--no-pub',
      '--tags',
      'golden',
      ...arguments,
    ], mode: ProcessStartMode.inheritStdio);
    exitCode = await process.exitCode;
  } finally {
    if (needsFixture) await config.delete();
  }
}
