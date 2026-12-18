import 'dart:io';

import 'package:openci_workflow/src/apksim_base_apk.dart';
import 'package:test/test.dart';

void main() {
  const kernel = 'assets/flutter_assets/kernel_blob.bin';
  const engine = 'lib/x86_64/libflutter.so';
  const asset = 'assets/flutter_assets/integration_test/runner-ca.crt';
  late Directory root;
  late File apk;
  late File output;

  Future<void> tool(String name, String script) async {
    final file = File('${root.path}/$name');
    await file.writeAsString('#!/bin/sh\nset -eu\n$script\n');
    expect((await Process.run('chmod', ['700', file.path])).exitCode, 0);
  }

  Future<void> fixture({String? without, String? extra}) async {
    final files = <String, String>{
      'AndroidManifest.xml': 'manifest',
      'classes.dex': 'dex',
      engine: 'engine',
      asset: 'certificates',
      kernel: 'dummy-login-secret',
      ?extra: 'old signature',
    }..remove(without);
    for (final entry in files.entries) {
      final file = File('${root.path}/${entry.key}');
      await file.parent.create(recursive: true);
      await file.writeAsString(entry.value);
    }
    final result = await Process.run(
      'zip',
      ['-q', '-0', apk.path, ...files.keys],
      workingDirectory: root.path,
    );
    expect(result.exitCode, 0);
  }

  Future<void> prepare() => prepareApksimBaseApk(
    apk: apk,
    output: output,
    buildTools: root,
    assetDigest: 'assets-v1',
  );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('apksim base ');
    apk = File('${root.path}/app-demo-debug.apk');
    output = File('${root.path}/base.apk');
    await tool('apksigner', r'test "$1" = verify && test -f "$2"');
    await tool('aapt2', r'''
test "$1" = dump && test "$2" = badging && test -f "$3"
echo application-debuggable''');
  });
  tearDown(() => root.delete(recursive: true));

  test('removes only the kernel and leaves the source unchanged', () async {
    await fixture();
    final before = await apk.readAsBytes();
    await prepare();
    expect(await apk.readAsBytes(), before);
    expect((await output.stat()).mode & 0x3f, 0);
    final names = await Process.run('unzip', ['-Z1', output.path]);
    expect(
      (names.stdout as String).trim().split('\n'),
      unorderedEquals([
        'AndroidManifest.xml',
        'classes.dex',
        engine,
        asset,
      ]),
    );
    final ca = await Process.run('unzip', ['-p', output.path, asset]);
    expect(ca.stdout, 'certificates');
    expect(
      String.fromCharCodes(await output.readAsBytes()),
      isNot(contains('dummy-login-secret')),
    );
  });

  test('refuses to overwrite the original or an existing base', () async {
    await fixture();
    await output.writeAsString('existing');
    await expectLater(prepare(), throwsA(isA<FileSystemException>()));
    expect(await output.readAsString(), 'existing');
    output = apk;
    final before = await apk.readAsBytes();
    await expectLater(prepare(), throwsA(isA<FileSystemException>()));
    expect(await apk.readAsBytes(), before);
    expect(
      root.listSync().where(
        (file) => file.path.contains('openci-apksim-base-'),
      ),
      isEmpty,
    );
  });

  Future<File> rebuild({String digest = 'assets-v1'}) async {
    final scratch = await root.createTemp('build ');
    final fresh = await File(
      '${scratch.path}/new.dill',
    ).writeAsString('new test');
    final signed = File('${root.path}/out/final.apk');
    await rebuildApksimApk(
      base: output,
      output: signed,
      buildTools: root,
      scratch: scratch,
      assetDigest: digest,
      kernel: fresh,
      keytool: '${root.path}/keytool',
    );
    return signed;
  }

  test('repackages the new kernel and checks alignment and signing', () async {
    await fixture();
    await prepare();
    await tool('keytool', r'touch "$3"');
    await tool('zipalign', r'''
if [ "$1" = "-c" ]; then test -f "$5"; else cp "$4" "$5"; fi''');
    await tool('apksigner', r'''
if [ "$1" = "sign" ]; then
  test -f "$3"
  cp "${10}" "$9"
else
  test "$1" = "verify" && test -f "$2"
fi''');
    final rebuilt = await rebuild();
    final data = await Process.run('unzip', ['-p', rebuilt.path, kernel]);
    expect(data.stdout, 'new test');
    expect(
      (await Process.run('unzip', ['-p', apk.path, kernel])).stdout,
      'dummy-login-secret',
    );
  });

  test('rejects changed assets before touching the base', () async {
    await fixture();
    await prepare();
    final before = await output.readAsBytes();
    await expectLater(rebuild(digest: 'changed'), throwsStateError);
    expect(await output.readAsBytes(), before);
    expect(File('${root.path}/out/final.apk').existsSync(), isFalse);
  });

  test(
    'rejects a failed signature check without forwarding tool output',
    () async {
      await fixture();
      await tool('apksigner', 'echo private-value >&2\nexit 1');
      await expectLater(
        prepare(),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            'apksigner failed (exit 1).',
          ),
        ),
      );
      expect(await output.exists(), isFalse);
    },
  );

  test('rejects a non-debuggable APK', () async {
    await fixture();
    await tool('aapt2', 'echo application-label:application-debuggable');
    await expectLater(prepare(), throwsStateError);
    expect(await output.exists(), isFalse);
  });

  for (final entry in [kernel, engine]) {
    test('rejects a missing $entry', () async {
      await fixture(without: entry);
      await expectLater(prepare(), throwsStateError);
      expect(await output.exists(), isFalse);
    });
  }

  test('rejects legacy signature files', () async {
    await fixture(extra: 'META-INF/CERT.RSA');
    await expectLater(prepare(), throwsStateError);
    expect(await output.exists(), isFalse);
  });

  test('rejects duplicate member names before copying', () async {
    await fixture(extra: 'classes.dey');
    // Rename both ZIP headers in place, keeping their byte offsets intact.
    final bytes = String.fromCharCodes(await apk.readAsBytes());
    await apk.writeAsBytes(
      bytes.replaceAll('classes.dey', 'classes.dex').codeUnits,
    );
    await expectLater(
      prepare(),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          'Duplicate APK entries.',
        ),
      ),
    );
    expect(await output.exists(), isFalse);
  });

  test('never publishes a template with a corrupt member', () async {
    await fixture();
    final bytes = String.fromCharCodes(await apk.readAsBytes());
    await apk.writeAsBytes(
      bytes.replaceFirst('certificates', 'cErtificates').codeUnits,
    );
    await expectLater(prepare(), throwsStateError);
    expect(await output.exists(), isFalse);
  });
}
