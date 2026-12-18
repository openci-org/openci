import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'apksim_base_apk.dart';

const apkBenchmarkMarker = 'OPENCI_REBUILT_DART_SUITE';
const _kernel = 'assets/flutter_assets/kernel_blob.bin';

// Flutter 3.50.3, Android x64 debug. Keep all intermediate data in this job.
// The APK and app.dill include the suite's compiled login credentials.
Future<void> benchmarkApksimBuild({
  required String project,
  required File suite,
  required String flutter,
  required List<String> arguments,
  required File original,
  required Directory scratch,
}) async {
  final sdk = Platform.environment['ANDROID_HOME']!;
  final tools = Directory(p.join(sdk, 'build-tools', '36.0.0'));
  final temp = scratch.absolute.path;
  final base = File('$temp/base.apk');
  final out = '$temp/assemble';
  final initial = '$project/build/app/intermediates/flutter/debug';
  final key = '${Platform.environment['HOME']}/.android/debug.keystore';

  stdout.writeln('APK benchmark | same job, no remote cache or transfer');
  final flags = await _time('full debug build', () async {
    final process = await Process.start(
      flutter,
      [...arguments, '--verbose'],
      workingDirectory: project,
    );
    // Capture the exact Flutter flags selected by Gradle, including defines.
    // Never relay verbose output or encoded defines to the workflow log.
    final errors = process.stderr.drain<void>();
    String? invocation;
    await for (final line
        in process.stdout
            .transform(const Utf8Decoder(allowMalformed: true))
            .transform(const LineSplitter())) {
      if (line.contains(' Command: ') &&
          line.contains(' assemble ') &&
          line.trimRight().endsWith(' debug_android_application')) {
        invocation = line;
      }
    }
    await errors;
    if (await process.exitCode != 0) throw StateError('Full APK build failed.');
    if (invocation == null) {
      throw StateError('Missing Flutter assemble invocation.');
    }
    return assemblyFlags(invocation);
  });
  await _time(
    'prepare unsigned base',
    () => prepareApksimBaseApk(
      apk: original,
      output: base,
      buildTools: tools,
    ),
  );

  // Change the real generated Dart entrypoint. apksim must report this marker
  // in addition to passing the original startup and login tests.
  final source = await suite.readAsString();
  const main = 'void main() {';
  if (!source.contains(main) || source.contains(apkBenchmarkMarker)) {
    throw StateError('Unexpected generated suite.');
  }
  await suite.writeAsString(
    source.replaceFirst(main, "$main\n  print('$apkBenchmarkMarker');"),
  );

  Future<void> assemble(String target) => _run(flutter, [
    'assemble',
    '--no-version-check',
    '--output',
    out,
    ...flags,
    target,
  ], cwd: project);

  Future<void> pack(String kernel, String name) async {
    final raw = '$temp/$name-raw.apk';
    final aligned = '$temp/$name-aligned.apk';
    final signed = '$temp/$name.apk';
    await _run('grep', ['-aFq', apkBenchmarkMarker, kernel]);
    await base.copy(raw);
    final entry = File('$temp/$_kernel');
    await entry.parent.create(recursive: true);
    await File(kernel).copy(entry.path);
    await _run('zip', ['-q', '-0', '-X', raw, _kernel], cwd: temp);
    final align = p.join(tools.path, 'zipalign');
    final signer = p.join(tools.path, 'apksigner');
    await _run(align, ['-P', '16', '4', raw, aligned]);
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
    await File(raw).delete();
    await File(aligned).delete();
  }

  final fullKernel = '$out/flutter_assets/kernel_blob.bin';
  await _time('base only, including signing and verification', () async {
    await assemble('debug_android_application');
    for (final directory in ['flutter_assets', 'native_assets']) {
      await _run('diff', [
        '-qr',
        '-x',
        'kernel_blob.bin',
        '$initial/$directory',
        '$out/$directory',
      ]);
    }
    await pack(fullKernel, 'base-only');
  });

  // The private output directory gives this assemble invocation its own ID.
  // Remove its intermediate state, then seed just app.dill from the first APK.
  final id = (await File('$out/.last_build_id').readAsString()).trim();
  if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(id)) {
    throw StateError('Bad Flutter build ID.');
  }
  final intermediate = Directory('$project/.dart_tool/flutter_build/$id');
  await intermediate.rename('$temp/cold-intermediates');
  await _time(
    'base + Dart seed, including restore, signing and verification',
    () async {
      await intermediate.create();
      final dill = File('${intermediate.path}/app.dill');
      final unzip = await Process.start('unzip', [
        '-p',
        original.absolute.path,
        _kernel,
      ]);
      final errors = unzip.stderr.drain<void>();
      await unzip.stdout.pipe(dill.openWrite());
      await errors;
      if (await unzip.exitCode != 0) {
        throw StateError('Could not restore Dart seed.');
      }
      await assemble('kernel_snapshot_program');
      await _run('cmp', ['-s', fullKernel, dill.path]);
      await pack(dill.path, 'incremental');
    },
  );
  stdout.writeln(
    'APK benchmark | verified identical fresh and incremental Dart kernels',
  );
}

List<String> assemblyFlags(String invocation) {
  final flags = invocation
      .split(' ')
      .where((arg) => arg.startsWith('-d') || arg.startsWith('--DartDefines='))
      .toList();
  if (!flags.contains('-dTargetPlatform=android') ||
      !flags.contains('-dBuildMode=debug') ||
      !flags.contains('-dAndroidArchs=android-x64') ||
      !flags.any((arg) => arg.startsWith('-dTargetFile=integration_test/')) ||
      !flags.any((arg) => arg.startsWith('--DartDefines='))) {
    throw StateError('Unexpected Flutter Android assembly flags.');
  }
  return flags;
}

Future<void> _run(String tool, List<String> args, {String? cwd}) async {
  final ProcessResult result;
  try {
    result = await Process.run(tool, args, workingDirectory: cwd);
  } on ProcessException {
    // A ProcessException includes the command line, which can contain defines.
    throw StateError('Could not start ${p.basename(tool)}.');
  }
  if (result.exitCode != 0) {
    throw StateError(
      'APK benchmark: ${p.basename(tool)} failed (exit ${result.exitCode}).',
    );
  }
}

Future<T> _time<T>(String label, Future<T> Function() run) async {
  final watch = Stopwatch()..start();
  final value = await run();
  stdout.writeln('APK benchmark | $label ${watch.elapsedMilliseconds} ms');
  return value;
}
