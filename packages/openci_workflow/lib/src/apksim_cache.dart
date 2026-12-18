import 'dart:io';

import 'apksim_base_apk.dart';
import 'apksim_cache_key.dart';

typedef CacheTransfer =
    Future<bool> Function({
      required String key,
      required String path,
    });

/// Never retry a failing Gradle build or test. Only the optional cache work
/// can fall back, and a rejected immutable entry cannot be replaced.
Future<void> buildWithApksimCache({
  required Future<String> Function() key,
  required CacheTransfer restore,
  required CacheTransfer save,
  required Future<void> Function() fullBuild,
  required String project,
  required File apk,
  required Directory tools,
  required String flutter,
  required List<String> options,
}) async {
  Directory? scratch;
  try {
    late final String cacheKey;
    late final File base;
    var hit = false;
    var stage = 'key';
    try {
      cacheKey = await _time(stage, key);
      final build = await Directory('$project/build').create(recursive: true);
      scratch = await build.createTemp('openci-apksim-');
      final dir = scratch;
      base = File('${dir.path}/base.apk');
      stage = 'restore';
      hit = await _time(stage, () => restore(key: cacheKey, path: base.path));
      if (hit) {
        final bundle = Directory('${dir.path}/bundle');
        stage = 'bundle';
        await _time(stage, () async {
          // Build fresh with the current suite and define file. Never restore
          // an app.dill or pass previous Gradle command lines to Flutter.
          final result = await Process.run(
            flutter,
            [
              'build',
              'bundle',
              ...options,
              '--no-pub',
              '--asset-dir',
              bundle.path,
            ],
            workingDirectory: project,
          );
          if (result.exitCode != 0) throw StateError('Bundle failed.');
        });
        stage = 'repack';
        await _time(stage, () async {
          final digest = await apksimAssetDigest(
            bundle,
            Directory('${bundle.path}/native_assets'),
          );
          await rebuildApksimApk(
            base: base,
            output: apk,
            buildTools: tools,
            scratch: dir,
            assetDigest: digest,
            kernel: File('${bundle.path}/kernel_blob.bin'),
          );
        });
        stdout.writeln('APK cache | hit, skipped Gradle');
        return;
      }
    } on Object {
      // Tool failures may contain private paths, defines or APK contents.
      stdout.writeln('APK cache | $stage unavailable, using Gradle');
      await _time('full build', fullBuild);
      return;
    }

    stdout.writeln('APK cache | miss');
    await _time('full build', fullBuild);
    try {
      const relative = 'build/app/intermediates/flutter/debug';
      stage = 'prepare';
      await _time(stage, () async {
        final digest = await apksimAssetDigest(
          Directory('$project/$relative/flutter_assets'),
          Directory('$project/$relative/native_assets'),
        );
        await prepareApksimBaseApk(
          apk: apk,
          output: base,
          buildTools: tools,
          assetDigest: digest,
        );
      });
      stage = 'save';
      final bytes = await base.length();
      final saved = await _time(
        stage,
        () => save(key: cacheKey, path: base.path),
      );
      stdout.writeln('APK cache | saved=$saved bytes=$bytes');
    } on Object {
      stdout.writeln('APK cache | $stage unavailable, using built APK');
    }
  } finally {
    await scratch?.delete(recursive: true);
  }
}

Future<T> _time<T>(String label, Future<T> Function() run) async {
  final timer = Stopwatch()..start();
  final value = await run();
  stdout.writeln('APK cache | $label ${timer.elapsedMilliseconds} ms');
  return value;
}
