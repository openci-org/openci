import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

const _kernel = 'assets/flutter_assets/kernel_blob.bin';

/// Creates an unsigned template from a trusted Flutter debug build for apksim.
///
/// Only the Dart kernel and APK signing block are removed. Native resources and
/// bundled assets can still be private. Keep the template in the same trust
/// boundary as the input APK.
Future<void> prepareApksimBaseApk({
  required File apk,
  required File output,
  required Directory buildTools,
  required String assetDigest,
}) async {
  final source = apk.absolute.path;
  await _run(p.join(buildTools.path, 'apksigner'), ['verify', source]);
  final badging = await _run(p.join(buildTools.path, 'aapt2'), [
    'dump',
    'badging',
    source,
  ]);
  final debuggable = const LineSplitter()
      .convert(badging)
      .contains('application-debuggable');
  final entries = await _entries(source);
  if (!debuggable ||
      !entries.contains('lib/x86_64/libflutter.so') ||
      !entries.contains(_kernel)) {
    throw StateError('Expected a Flutter debug APK for Android x64.');
  }
  // v1 signatures are ZIP entries. Copying them would retain stale digests.
  final v1 = RegExp(
    r'^META-INF/(MANIFEST\.MF|SIG-[^/]*|[^/]+\.(SF|RSA|DSA|EC))$',
    caseSensitive: false,
  );
  if (entries.any(v1.hasMatch)) {
    throw StateError('APK v1 signatures are not supported.');
  }

  final staging = await output.parent.createTemp('openci-apksim-base-');
  try {
    final base = File(p.join(staging.absolute.path, 'base.apk'));
    // Info-ZIP copies compressed members into a new archive. This also drops
    // the signing block outside the ZIP members.
    await _run('zip', [
      '-q',
      '-U',
      source,
      '-x',
      _kernel,
      '--out',
      base.path,
    ]);
    // Keep the Flutter and native asset fingerprint outside the APK members.
    // Info-ZIP cannot set a comment during the copy operation.
    final comment = await Process.start('zip', ['-q', '-z', base.path]);
    final drained = Future.wait([
      comment.stdout.drain<void>(),
      comment.stderr.drain<void>(),
    ]);
    comment.stdin.writeln(assetDigest);
    await comment.stdin.close();
    await drained;
    if (await comment.exitCode != 0) {
      throw StateError('Could not record APK asset digest.');
    }
    await _run('unzip', ['-tqq', base.path]);
    entries.remove(_kernel);
    final kept = await _entries(base.path);
    if (kept.length != entries.length || !kept.containsAll(entries)) {
      throw StateError('Unexpected entries in the apksim base APK.');
    }
    await _run('chmod', ['600', base.path]);

    // Reserve the name so even an alias of the input cannot be overwritten.
    await output.create(exclusive: true);
    try {
      await base.rename(output.path);
    } catch (_) {
      await output.delete();
      rethrow;
    }
  } finally {
    await staging.delete(recursive: true);
  }
}

/// Replace only the Dart kernel. No archive entry is extracted to disk.
Future<void> rebuildApksimApk({
  required File base,
  required File output,
  required Directory buildTools,
  required Directory scratch,
  required String assetDigest,
  required File kernel,
  String keytool = 'keytool',
}) async {
  final comment = await _run('unzip', ['-z', base.absolute.path]);
  if (!comment.trimRight().endsWith('\n$assetDigest')) {
    throw StateError('Flutter or native assets changed.');
  }
  final entries = await _entries(base.absolute.path);
  if (!entries.contains('lib/x86_64/libflutter.so') ||
      entries.contains(_kernel) ||
      await kernel.length() == 0) {
    throw StateError('Invalid apksim base or kernel.');
  }
  final raw = base.absolute.path;
  final dir = scratch.absolute.path;
  final aligned = '$dir/aligned.apk';
  final signed = '$dir/signed.apk';
  final entry = File('$dir/$_kernel');
  await entry.parent.create(recursive: true);
  await kernel.rename(entry.path);
  await _run('zip', ['-q', '-0', '-X', raw, _kernel], cwd: dir);
  final align = p.join(buildTools.path, 'zipalign');
  final signer = p.join(buildTools.path, 'apksigner');
  await _run(align, ['-P', '16', '4', raw, aligned]);
  // A fresh VM can skip Gradle before it has created a debug keystore.
  final key = '$dir/debug.keystore';
  await _run(keytool, [
    '-genkeypair',
    '-keystore',
    key,
    '-alias',
    'androiddebugkey',
    '-storepass',
    'android',
    '-keypass',
    'android',
    '-keyalg',
    'RSA',
    '-dname',
    'CN=Android Debug,O=Android,C=US',
  ]);
  await _run(signer, [
    'sign',
    '--ks',
    key,
    '--ks-pass',
    'pass:android',
    '--v4-signing-enabled',
    'false',
    '--out',
    signed,
    aligned,
  ]);
  await _run(align, ['-c', '-P', '16', '4', signed]);
  await _run(signer, ['verify', signed]);
  await output.parent.create(recursive: true);
  await File(signed).rename(output.path);
}

Future<Set<String>> _entries(String path) async {
  final names = const LineSplitter().convert(
    await _run('unzip', ['-Z1', path]),
  );
  final entries = names.toSet();
  if (entries.length != names.length) {
    throw StateError('Duplicate APK entries.');
  }
  return entries;
}

Future<String> _run(
  String executable,
  List<String> arguments, {
  String? cwd,
}) async {
  final result = await Process.run(
    executable,
    arguments,
    workingDirectory: cwd,
  );
  if (result.exitCode != 0) {
    // The tools can print manifest values and asset paths from the input APK.
    throw StateError(
      '${p.basename(executable)} failed (exit ${result.exitCode}).',
    );
  }
  return result.stdout as String;
}
