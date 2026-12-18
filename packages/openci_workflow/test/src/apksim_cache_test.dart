import 'dart:io';

import 'package:openci_workflow/src/apksim_cache.dart';
import 'package:test/test.dart';

void main() {
  late Directory root;
  late File apk;
  late File flutter;
  late int builds;
  late int saves;
  late bool hit;
  late bool failBuild;

  Future<File> tool(String name, String script) async {
    final file = File('${root.path}/$name');
    await file.writeAsString('#!/bin/sh\nset -eu\n$script\n');
    expect((await Process.run('chmod', ['700', file.path])).exitCode, 0);
    return file;
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('apksim workflow ');
    apk = File('${root.path}/app.apk');
    flutter = await tool('flutter', r'''
test "$1" = build && test "$2" = bundle
test "$3" = --debug && test "$4" = --dart-define-from-file=current
test "$5" = --no-pub && test "$6" = --asset-dir
mkdir "$7"
echo assets > "$7/AssetManifest.bin"
echo fresh > "$7/kernel_blob.bin"
touch bundled
''');
    builds = saves = 0;
    hit = failBuild = false;
  });
  tearDown(() => root.delete(recursive: true));

  Future<void> build() => buildWithApksimCache(
    key: () async => 'key',
    restore: ({required key, required path}) async {
      if (hit) await File(path).writeAsString('invalid zip');
      return hit;
    },
    save: ({required key, required path}) async {
      saves++;
      throw const SocketException('cache unavailable');
    },
    fullBuild: () async {
      builds++;
      if (failBuild) throw StateError('Gradle failed');
      const assets = 'build/app/intermediates/flutter/debug/flutter_assets';
      for (final filename in [
        '$assets/AssetManifest.bin',
        'assets/flutter_assets/kernel_blob.bin',
        'lib/x86_64/libflutter.so',
      ]) {
        final file = File('${root.path}/$filename');
        await file.parent.create(recursive: true);
        await file.writeAsString('fixture');
      }
      final result = await Process.run('zip', [
        '-q',
        apk.path,
        'assets/flutter_assets/kernel_blob.bin',
        'lib/x86_64/libflutter.so',
      ], workingDirectory: root.path);
      expect(result.exitCode, 0);
    },
    project: root.path,
    apk: apk,
    tools: root,
    flutter: flutter.path,
    options: ['--debug', '--dart-define-from-file=current'],
  );

  test('a failed save keeps the full build and cleans staging', () async {
    await tool('aapt2', 'echo application-debuggable');
    await tool('apksigner', 'exit 0');
    await build();
    expect(builds, 1);
    expect(saves, 1);
    expect(await apk.exists(), isTrue);
    expect(Directory('${root.path}/build').listSync().map((e) => e.path), [
      '${root.path}/build/app',
    ]);
  });

  test('a corrupt hit falls back once without overwriting the cache', () async {
    hit = true;
    await build();
    expect(await File('${root.path}/bundled').exists(), isTrue);
    expect(builds, 1);
    expect(saves, 0);
    expect(await apk.exists(), isTrue);
  });

  test('a bundle failure falls back to Gradle', () async {
    hit = true;
    await tool('flutter', 'exit 1');
    await build();
    expect(builds, 1);
    expect(saves, 0);
  });

  test('a real Gradle failure propagates on a miss and on fallback', () async {
    failBuild = true;
    for (hit in [false, true]) {
      builds = 0;
      await expectLater(build(), throwsStateError);
      expect(builds, 1);
      expect(saves, 0);
    }
  });
}
