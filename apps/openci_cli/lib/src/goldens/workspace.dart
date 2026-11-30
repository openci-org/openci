import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// POSIX wire paths are checked again by the Linux worker.
bool validGoldenPath(String path) =>
    path.isNotEmpty &&
    !path.contains(RegExp(r'[\x00-\x1f\x7f-\x9f\\:]')) &&
    path
        .split('/')
        .every(
          (part) =>
              part.isNotEmpty &&
              part != '.' &&
              part != '..' &&
              part.toLowerCase() != '.git',
        );

bool isBaseline(String path) {
  final parts = path.split('/');
  return validGoldenPath(path) &&
      parts.first == 'test' &&
      parts.length >= 3 &&
      parts.sublist(1, parts.length - 1).contains('goldens') &&
      path.endsWith('.png');
}

Future<List<int>> _git(Directory directory, List<String> args) async {
  final result = await Process.run(
    'git',
    args,
    workingDirectory: directory.path,
    stdoutEncoding: null,
    stderrEncoding: null,
  );
  if (result.exitCode != 0) {
    throw FormatException('Git could not read the working tree.');
  }
  return result.stdout as List<int>;
}

Future<List<String>> _names(Directory directory, List<String> args) async =>
    utf8
        .decode(await _git(directory, args))
        .split('\x00')
        .where((p) => p.isNotEmpty)
        .toList();

class GoldenWorkspace {
  GoldenWorkspace._(
    this.root,
    this.package,
    this.repository,
    this.flutterVersion,
  );
  final Directory root;
  final String package;
  final String repository;
  final String? flutterVersion;

  static Future<GoldenWorkspace> open(Directory directory) async {
    final cwd = Directory(await directory.resolveSymbolicLinks());
    final root = Directory(
      utf8
          .decode(await _git(cwd, ['rev-parse', '--show-toplevel']))
          .trimRight(),
    );
    final package = p.split(p.relative(cwd.path, from: root.path)).join('/');
    if ((package != '.' && !validGoldenPath(package)) ||
        !await File(p.join(cwd.path, 'pubspec.yaml')).exists()) {
      throw const FormatException(
        'Run inside a Flutter package, or specify --dir.',
      );
    }
    final remote = utf8
        .decode(await _git(root, ['remote', 'get-url', 'origin']))
        .trim();
    final match = RegExp(
      r'^(?:https://github\.com/|git@github\.com:|ssh://git@github\.com/)([a-zA-Z0-9_.-]+/[a-zA-Z0-9_.-]+?)(?:\.git)?/?$',
      caseSensitive: false,
    ).firstMatch(remote);
    if (match == null) {
      throw const FormatException(
        'The origin must be a connected GitHub repository.',
      );
    }
    String? version;
    for (var dir = cwd; ; dir = dir.parent) {
      final config = File(p.join(dir.path, '.fvmrc'));
      if (await config.exists()) {
        final json = jsonDecode(await config.readAsString());
        version = json['flutter'] as String?;
        if (version == null ||
            !RegExp(r'^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?$').hasMatch(version)) {
          throw const FormatException('Pin a Flutter release in .fvmrc.');
        }
        break;
      }
      if (p.equals(dir.path, root.path)) break;
    }
    return GoldenWorkspace._(root, package, match[1]!, version);
  }

  Future<GoldenSnapshot> snapshot(String? candidate) async {
    String? base;
    if (candidate != null && RegExp(r'^[a-f0-9]{40}$').hasMatch(candidate)) {
      final result = await Process.run(
        'git',
        ['cat-file', '-e', '$candidate^{commit}'],
        workingDirectory: root.path,
        stdoutEncoding: null,
        stderrEncoding: null,
      );
      if (result.exitCode == 0) base = candidate;
    }
    final untracked = await _names(root, [
      'ls-files',
      '--others',
      '--exclude-standard',
      '-z',
      for (final pattern in [
        '.dart_tool/',
        '.fvm/',
        'build/',
        '.git/',
        '.env',
        '.env.*',
        '*.p8',
        '*.p12',
        '*.pem',
        '*.key',
        '*.jks',
        '*.keystore',
        '.ssh/',
        '.aws/',
        'id_rsa',
        'id_ed25519',
        '*service-account*.json',
      ])
        '--exclude=$pattern',
    ]);
    final paths = untracked.toSet();
    for (final entry in await _names(root, ['ls-files', '--stage', '-z'])) {
      final tab = entry.indexOf('\t');
      final path = entry.substring(tab + 1);
      if (entry.startsWith('160000 ')) {
        throw FormatException('Git submodules are unsupported: $path');
      }
      final type = await FileSystemEntity.type(
        p.join(root.path, path),
        followLinks: false,
      );
      // An unstaged deletion can leave an index entry where a directory or
      // one of its parents has been replaced in the working tree.
      if (type != FileSystemEntityType.directory &&
          type != FileSystemEntityType.notFound) {
        paths.add(path);
      }
    }
    final baseBlobs = <String, String>{};
    if (base != null) {
      for (final entry in await _names(root, [
        'ls-tree',
        '-rz',
        '--full-tree',
        base,
      ])) {
        final tab = entry.indexOf('\t');
        final header = entry.substring(0, tab).split(' ');
        if (header.first == '100644' || header.first == '100755') {
          baseBlobs[entry.substring(tab + 1)] = header.last;
        }
      }
    }
    final files = <Map<String, Object>>[];
    final baselines = <String, String>{};
    var bytes = 0;
    for (final path in paths.toList()..sort()) {
      final file = await checkedFile(root, path);
      if (!await file.exists()) continue;
      final before = await file.stat();
      if (before.size > 64 * 1024 * 1024) {
        throw FormatException('File too large for golden update: $path');
      }
      final data = await file.readAsBytes();
      final after = await file.stat();
      if (before.size != data.length ||
          before.modified != after.modified ||
          before.mode != after.mode) {
        throw FormatException('File changed while collecting inputs: $path');
      }
      final relative = _baselinePath(path);
      final digest = sha256.convert(data).toString();
      if (relative != null) baselines[relative] = digest;
      var upload = true;
      if (baseBlobs.containsKey(path)) {
        // Compare raw bytes, including smudged LFS assets and CRLF checkouts.
        final blob = BytesBuilder(copy: false)
          ..add(ascii.encode('blob ${data.length}\x00'))
          ..add(data);
        upload = sha1.convert(blob.takeBytes()).toString() != baseBlobs[path];
      }
      if (upload) bytes += data.length;
      if (bytes > 128 * 1024 * 1024 || files.length >= 20000) {
        throw const FormatException(
          'Golden snapshot exceeds the upload limit.',
        );
      }
      files.add({
        'path': path,
        'sha256': digest,
        if (upload) 'data': base64Encode(data),
        'executable': (before.mode & 0x49) != 0,
      });
    }
    final compressed = gzip.encode(
      utf8.encode(jsonEncode({'version': 1, 'base': base, 'files': files})),
    );
    return GoldenSnapshot(base, compressed, baselines);
  }

  String? _baselinePath(String path) {
    final prefix = package == '.' ? '' : '$package/';
    if (!path.startsWith(prefix)) return null;
    final relative = path.substring(prefix.length);
    return isBaseline(relative) ? relative : null;
  }

  Directory get packageDirectory =>
      Directory(p.join(root.path, p.joinAll(package.split('/'))));
}

class GoldenSnapshot {
  GoldenSnapshot(this.base, this.compressed, this.baselines);
  final String? base;
  final List<int> compressed;
  final Map<String, String> baselines;
  late final String digest = sha256.convert(compressed).toString();
}

/// Check every component before reading files or replacing local baselines.
Future<File> checkedFile(Directory root, String relative) async {
  if (!validGoldenPath(relative)) {
    throw FormatException('Invalid repository path: $relative');
  }
  final parts = relative.split('/');
  var path = root.path;
  for (var i = 0; i < parts.length; i++) {
    path = p.join(path, parts[i]);
    final type = await FileSystemEntity.type(path, followLinks: false);
    if (type == FileSystemEntityType.notFound) continue;
    final expected = i == parts.length - 1
        ? FileSystemEntityType.file
        : FileSystemEntityType.directory;
    if (type != expected) {
      throw FormatException('Unsupported file or symbolic link: $relative');
    }
  }
  return File(path);
}
