import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// Cache only across edits to Dart sources. Keep Gradle, manifests, lockfiles,
/// plugin sources, build hooks and other tracked inputs in the fingerprint.
Future<String> apksimCacheKey({
  required String workspace,
  required String project,
  required String flutterVersion,
  required List<String> targets,
  required bool bundleRunnerCa,
}) async {
  final files = await Process.run(
    'git',
    ['ls-files', '-z', '--cached', '--others', '--exclude-standard'],
    workingDirectory: workspace,
  );
  if (files.exitCode != 0) throw StateError('Missing Git checkout.');
  final paths = <String, File>{};
  for (final name in (files.stdout as String).split('\u0000')) {
    if (name.isEmpty) continue;
    final parts = p.split(name);
    if (name.endsWith('.dart') &&
        !parts.contains('android') &&
        (parts.contains('lib') || parts.contains('integration_test'))) {
      continue;
    }
    paths[name] = File(p.join(workspace, name));
  }

  // Include generated Android inputs such as google-services.json even when
  // ignored by Git. A clean runner has not run Gradle at lookup time.
  final android = Directory(p.join(project, 'android'));
  await for (final file in android.list(recursive: true, followLinks: false)) {
    if (file is File) paths[p.relative(file.path, from: workspace)] = file;
  }
  final digest = await _digest(paths, [
    p.relative(project, from: workspace),
    flutterVersion,
    targets,
    bundleRunnerCa,
  ]);
  return 'apksim-android-x64-debug-v1-$digest';
}

/// Compare the outputs of Gradle's debug Android assembly and a fresh Flutter
/// bundle. The latter places native_assets and its build ID inside the bundle.
Future<String> apksimAssetDigest(Directory bundle, Directory native) async {
  final files = <String, File>{};
  for (final dir in [bundle, native]) {
    if (dir == native && !await dir.exists()) continue;
    await for (final file in dir.list(recursive: true, followLinks: false)) {
      if (file is Directory) continue;
      if (file is! File) throw StateError('Unexpected asset type.');
      final name = p.relative(file.path, from: dir.path);
      if (dir == bundle &&
          (name == 'kernel_blob.bin' ||
              name == '.last_build_id' ||
              name.startsWith('native_assets/'))) {
        continue;
      }
      files[dir == bundle ? 'flutter/$name' : 'native/$name'] = file;
    }
  }
  if (!files.containsKey('flutter/AssetManifest.bin')) {
    throw StateError('Incomplete Flutter bundle.');
  }
  return _digest(files, []);
}

Future<String> _digest(Map<String, File> files, List<Object> config) async {
  final inputs = <Object>[...config];
  for (final name in files.keys.toList()..sort()) {
    final file = files[name]!;
    if (await FileSystemEntity.type(file.path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw StateError('Expected a regular file.');
    }
    inputs.add([name, (await sha256.bind(file.openRead()).single).toString()]);
  }
  return sha256.convert(utf8.encode(jsonEncode(inputs))).toString();
}
