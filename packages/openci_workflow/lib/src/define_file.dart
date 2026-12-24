import 'dart:convert';
import 'dart:io';
import 'dart:math';

Future<File> createDefineFile(Map<String, String> values) async {
  final contents = jsonEncode(values);
  final random = Random.secure();
  final id = base64Url.encode(List.generate(18, (_) => random.nextInt(256)));
  final file = File.fromUri(
    Directory.systemTemp.uri.resolve('openci-env-$id.json'),
  );
  await file.create(exclusive: true);
  try {
    final result = await Process.run('chmod', ['600', file.path]);
    if (result.exitCode != 0) {
      throw FileSystemException(
        'Could not restrict secret file permissions',
        file.path,
      );
    }
    return await file.writeAsString(contents);
  } catch (_) {
    await file.delete();
    rethrow;
  }
}
