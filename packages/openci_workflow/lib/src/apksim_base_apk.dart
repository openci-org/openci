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

Future<String> _run(String executable, List<String> arguments) async {
  final result = await Process.run(executable, arguments);
  if (result.exitCode != 0) {
    // The tools can print manifest values and asset paths from the input APK.
    throw StateError(
      '${p.basename(executable)} failed (exit ${result.exitCode}).',
    );
  }
  return result.stdout as String;
}
