import 'dart:io';

import 'package:openci_workflow/src/apksim_cache_key.dart';
import 'package:test/test.dart';

void main() {
  late Directory root;
  late String app;

  Future<File> write(String path, String contents) async {
    final file = File('${root.path}/$path');
    await file.parent.create(recursive: true);
    return file.writeAsString(contents);
  }

  Future<String> key({
    String flutter = '3.50.3',
    List<String> targets = const ['one.dart', 'two.dart'],
    bool ca = true,
  }) => apksimCacheKey(
    workspace: root.path,
    project: app,
    flutterVersion: flutter,
    targets: targets,
    bundleRunnerCa: ca,
  );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('apk inputs ');
    app = '${root.path}/app';
    await write('app/android/app/build.gradle.kts', 'debug');
    await write('app/lib/main.dart', 'before');
    await write('app/integration_test/startup.dart', 'before');
    await write('pubspec.lock', 'packages');
    await write('.gitignore', 'google-services.json\n');
    await write('app/android/app/google-services.json', 'ignored');
    for (final args in [
      ['init', '-q'],
      ['add', '.'],
    ]) {
      final result = await Process.run(
        'git',
        args,
        workingDirectory: root.path,
      );
      expect(result.exitCode, 0);
    }
  });
  tearDown(() => root.delete(recursive: true));

  test(
    'survives Dart edits and randomly named generated suite files',
    () async {
      final original = await key();
      await write('app/lib/main.dart', 'after');
      await write('app/integration_test/startup.dart', 'after');
      await write('app/integration_test/openci_123/main.dart', 'suite');
      expect(await key(), original);
      expect(
        original,
        matches(RegExp(r'^apksim-android-x64-debug-v1-[0-9a-f]{64}$')),
      );
    },
  );

  test(
    'invalidates on build settings, target order and toolchain changes',
    () async {
      final original = await key();
      expect(await key(ca: false), isNot(original));
      expect(await key(flutter: 'next'), isNot(original));
      expect(await key(targets: ['two.dart', 'one.dart']), isNot(original));
      for (final path in [
        'app/android/app/build.gradle.kts',
        'app/android/app/google-services.json',
        'pubspec.lock',
        'app/pubspec.yaml',
        'plugin/android/src/main/Plugin.kt',
        'plugin/hook/build.dart',
        'app/assets/image.png',
      ]) {
        final before = await key();
        await write(path, 'new');
        expect(await key(), isNot(before), reason: path);
      }
    },
  );

  test('compares real assets across Gradle and Flutter layouts', () async {
    Future<String> digest(String bundle, String native) => apksimAssetDigest(
      Directory('${root.path}/$bundle'),
      Directory('${root.path}/$native'),
    );
    await write('debug/flutter_assets/AssetManifest.bin', 'manifest');
    await write('debug/flutter_assets/kernel_blob.bin', 'old credentials');
    await write('debug/native_assets/lib/lib.so', 'lib');
    final original = await digest(
      'debug/flutter_assets',
      'debug/native_assets',
    );
    await write('bundle/AssetManifest.bin', 'manifest');
    await write('bundle/kernel_blob.bin', 'new credentials');
    await write('bundle/.last_build_id', 'ignored');
    await write('bundle/native_assets/lib/lib.so', 'lib');
    expect(await digest('bundle', 'bundle/native_assets'), original);
    await write('bundle/native_assets/lib/lib.so', 'modified');
    expect(await digest('bundle', 'bundle/native_assets'), isNot(original));
    await write('bundle/native_assets/lib/lib.so', 'lib');
    await write('bundle/file', 'additional asset');
    expect(await digest('bundle', 'bundle/native_assets'), isNot(original));
  });
}
