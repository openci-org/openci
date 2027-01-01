// Standalone Dart VM helper, installed by Incus before running any user code.
// A full snapshot never needs Git credentials or a checkout in this VM.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

const _mib = 1024 * 1024;
const _maxResult = 64 * _mib;
const _maxSource = 128 * _mib;

void _require(bool ok) {
  if (!ok) throw const FormatException('Invalid golden transfer.');
}

String _checked(Directory root, String name) {
  var path = root.path;
  _require(!RegExp(r'[\\:\x00-\x1f\x7f-\x9f]').hasMatch(name));
  for (final part in name.split('/')) {
    _require(!{'', '.', '..', '.git'}.contains(part.toLowerCase()));
    path = '$path/$part';
    _require(
      FileSystemEntity.typeSync(path, followLinks: false) !=
          FileSystemEntityType.link,
    );
  }
  return path;
}

Future<String> _digest(File file) async {
  final result = await Process.run(
    Platform.isMacOS ? '/usr/bin/shasum' : '/usr/bin/sha256sum',
    [
      if (Platform.isMacOS) ...['-a', '256'],
      file.path,
    ],
    includeParentEnvironment: false,
  );
  _require(result.exitCode == 0);
  final hash = (result.stdout as String).split(' ').first;
  _require(RegExp(r'^[a-f0-9]{64}$').hasMatch(hash));
  return hash;
}

// A streaming reverse proxy can replace Content-Length with chunked transfer.
// Enforce the same limit as the upload endpoint while receiving each chunk.
Future<void> receiveSnapshot(
  Stream<List<int>> body,
  int length,
  File archive,
) async {
  const maxBytes = _maxSource + _mib;
  _require(length == -1 || length > 0 && length <= maxBytes);
  var size = 0;
  await body
      .map((chunk) {
        size += chunk.length;
        _require(size <= maxBytes);
        return chunk;
      })
      .pipe(archive.openWrite());
  _require(size > 0 && (length == -1 || size == length));
}

Future<void> restore(Directory root, File gzipFile, String digest) async {
  _require(
    await gzipFile.length() <= _maxSource + _mib &&
        await _digest(gzipFile) == digest,
  );
  final buffer = BytesBuilder(copy: false);
  await for (final bytes in gzipFile.openRead().transform(gzip.decoder)) {
    _require(buffer.length + bytes.length <= 2 * _maxSource);
    buffer.add(bytes);
  }
  final snapshot = jsonDecode(utf8.decode(buffer.takeBytes())) as Map;
  final files = snapshot['files'] as List;
  _require(
    snapshot['version'] == 1 &&
        snapshot['base'] == null &&
        files.length <= 20000,
  );
  var size = 0;
  for (final item in files) {
    final target = File(_checked(root, item['path'] as String));
    final data = base64Decode(item['data'] as String);
    size += data.length;
    _require(size <= _maxSource && data.length <= 64 * _mib);
    await target.parent.create(recursive: true);
    await target.create(exclusive: true);
    await target.writeAsBytes(data);
    if (item['executable'] == true) {
      final mode = await Process.run('/bin/chmod', [
        '755',
        target.path,
      ], includeParentEnvironment: false);
      _require(mode.exitCode == 0);
    }
  }
}

Future<Map<String, String>> _baselines(Directory package) async {
  final test = Directory(_checked(package, 'test'));
  final files = <String, String>{};
  if (!await test.exists()) return files;
  await for (final entity in test.list(recursive: true, followLinks: false)) {
    if (entity is! File ||
        !entity.path.endsWith('.png') ||
        !entity.path.contains('/goldens/')) {
      continue;
    }
    final name = entity.path.substring(package.path.length + 1);
    _checked(package, name);
    _require(await entity.length() <= _maxResult);
    files[name] = await _digest(entity);
  }
  return files;
}

typedef Runner = Future<void> Function(List<String> argv, Directory cwd);

Future<void> render(
  Directory root,
  String name,
  File output,
  Runner run,
) async {
  final package = name == '.' ? root : Directory(_checked(root, name));
  _require(await File(_checked(package, 'pubspec.yaml')).exists());
  final before = await _baselines(package);
  await run(['flutter', 'pub', 'get'], package);
  final hooks = ['tool/genuineci_goldens.dart', 'tool/openci_goldens.dart'];
  final hook = hooks
      .where((file) => File(_checked(package, file)).existsSync())
      .firstOrNull;
  await run([
    if (hook == null) ...[
      'flutter',
      'test',
      '--no-pub',
    ] else ...[
      'dart',
      'run',
      hook,
    ],
    '--update-goldens',
  ], package);
  if (name != '.') _checked(root, name);
  final after = await _baselines(package);
  _require(after.isNotEmpty);
  final files = <Map<String, String>>[];
  var size = 0;
  for (final path in after.keys.toList()..sort()) {
    if (after[path] == before[path]) continue;
    final bytes = await File(_checked(package, path)).readAsBytes();
    _require(
      bytes.length >= 8 && base64Encode(bytes.sublist(0, 8)) == 'iVBORw0KGgo=',
    );
    size += 4 * ((bytes.length + 2) ~/ 3) + utf8.encode(path).length * 6 + 150;
    _require(size <= _maxResult && files.length < 2048);
    files.add({
      'path': path,
      'sha256': after[path]!,
      'data': base64Encode(bytes),
    });
  }
  await output.create(exclusive: true);
  await output.writeAsString(jsonEncode({'version': 1, 'files': files}));
}

Future<void> _run(List<String> argv, Directory package) async {
  final version = Platform.environment['OPENCI_GOLDEN_FLUTTER']!;
  final sdk =
      '/home/admin/fvm/${version.isEmpty ? 'default' : 'versions/$version'}';
  final child = await Process.start(
    '$sdk/bin/${argv.first}',
    argv.sublist(1),
    workingDirectory: package.path,
    includeParentEnvironment: false,
    environment: {
      'HOME': '/home/admin',
      'CI': 'true',
      'FLUTTER_ROOT': sdk,
      'PATH':
          '$sdk/bin:/home/admin/.pub-cache/bin:/usr/local/bin:/usr/bin:/bin',
      'LANG': 'C.UTF-8',
    },
    mode: ProcessStartMode.inheritStdio,
  );
  _require(await child.exitCode == 0);
}

Future<void> main() async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 30);
  try {
    final env = Platform.environment;
    final uri = Uri.parse(env['OPENCI_ARTIFACT_URL']!);
    _require(uri.scheme == 'https' && uri.userInfo.isEmpty);
    Future<HttpClientRequest> request(String method) async {
      final req = await client.openUrl(method, uri);
      req.followRedirects = false;
      req.headers.set(
        'authorization',
        'Bearer ${env['OPENCI_ARTIFACT_TOKEN']}',
      );
      return req;
    }

    final dir = await Directory.systemTemp.createTemp('genuineci-');
    final archive = File('${dir.path}/source.gz');
    final root = await Directory('${dir.path}/src').create();
    final response = await (await request('GET')).close();
    _require(response.statusCode == 200);
    await receiveSnapshot(response, response.contentLength, archive);
    await restore(root, archive, response.headers.value('x-genuineci-sha256')!);
    final result = File('${dir.path}/result.json');
    await render(root, env['OPENCI_GOLDEN_PACKAGE']!, result, _run);
    final put = await request('PUT');
    put.contentLength = await result.length();
    put.headers.set('x-genuineci-sha256', await _digest(result));
    await put.addStream(result.openRead());
    final uploaded = await put.close();
    await uploaded.drain<void>();
    _require(uploaded.statusCode >= 200 && uploaded.statusCode < 300);
  } on Object {
    stderr.writeln(
      'Golden update failed during transfer, rendering or validation.',
    );
    exitCode = 1;
  } finally {
    client.close(force: true);
  }
}
