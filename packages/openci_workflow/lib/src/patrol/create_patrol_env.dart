import 'dart:io';

import 'package:path/path.dart' as p;

Future<void> createPatrolEnv(String directory, Map<String, String> env) async {
  if (env.isEmpty) return;
  final contents = StringBuffer();
  for (final MapEntry(:key, :value) in env.entries) {
    if (value.isEmpty) {
      throw StateError("Secret '$key' is empty.");
    }
    if (value.contains(RegExp(r'[\r\n]'))) {
      throw ArgumentError("Secret '$key' must be a single line.");
    }
    contents.writeln('$key="$value"');
  }
  final file = File(p.join(directory, '.patrol.env'));
  await file.create(exclusive: true);
  await file.writeAsString(contents.toString());
}
