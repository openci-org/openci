import 'dart:io';

import 'package:openci_workflow/openci_workflow.dart';

const _key = 'cross-vm-200m-bb78414a649fcd55';
const _sizeMiB = 200;

Future<void> main() async {
  final ci = await OpenCI.init(
    workflowName: 'Workflow cache cross-VM check',
    machine: MachineType.linuxMedium,
    flutterVersion: FlutterVersion.v3_50_3,
    ciTriggers: [
      CITrigger.pullRequest(
        branch: '*',
        triggerPaths: ['openci/sdk/cache_cross_vm.dart'],
      ),
    ],
  );

  // Run 20959 on the first commit wrote this random file. Never rebuild on a miss.
  await _probe(
    ci,
    firstSha:
        '089aeda036d1e5301ef1cc551bc604ad65f7c814365f4f95c305c464b6da743b',
    firstBoot: '9627377c124e0608',
  );
}

Future<void> _probe(
  OpenCI ci, {
  required String firstSha,
  required String firstBoot,
}) async {
  final bootIdHash = await _sha256('/proc/sys/kernel/random/boot_id');
  final boot = bootIdHash.substring(0, 16);
  stdout.writeln(
    'CACHE_PROBE run=${ci.runNumber} boot=$boot cpus=${Platform.numberOfProcessors}',
  );
  if (firstBoot == boot) throw StateError('Same boot as the first run');
  final dir = await Directory.systemTemp.createTemp('openci-cache-probe-');
  final file = File('${dir.path}/fixture.bin');
  try {
    final timer = Stopwatch()..start();
    final hit = await ci.cache.restore(key: _key, path: file.path);
    stdout.writeln(
      'CACHE_PROBE hit=$hit restore_ms=${timer.elapsedMilliseconds}',
    );
    if (firstSha.isEmpty) {
      if (hit || await file.exists()) {
        throw StateError('Expected an empty cache');
      }
      timer.reset();
      final result = await Process.run('dd', [
        'if=/dev/urandom',
        'of=${file.path}',
        'bs=1048576',
        'count=$_sizeMiB',
      ]);
      if (result.exitCode != 0) throw StateError('Failed to generate fixture');
      stdout.writeln('CACHE_PROBE generate_ms=${timer.elapsedMilliseconds}');
    } else if (!hit) {
      throw StateError('Expected a cache hit on the second VM');
    }

    timer.reset();
    final size = await file.length();
    if (size != _sizeMiB * 1024 * 1024) throw StateError('Unexpected size');
    final sha = await _sha256(file.path);
    stdout.writeln(
      'CACHE_PROBE bytes=$size sha256=$sha verify_ms=${timer.elapsedMilliseconds}',
    );
    if (firstSha.isEmpty) {
      timer.reset();
      final saved = await ci.cache.save(key: _key, path: file.path);
      stdout.writeln(
        'CACHE_PROBE saved=$saved save_ms=${timer.elapsedMilliseconds}',
      );
      if (!saved) throw StateError('Failed to save fixture');
    } else if (sha != firstSha) {
      throw StateError('Restored fixture differs from the first run');
    }
    stdout.writeln('CACHE_PROBE dart_peak_rss_bytes=${ProcessInfo.maxRss}');
  } finally {
    await dir.delete(recursive: true);
  }
}

Future<String> _sha256(String path) async {
  final result = await Process.run('sha256sum', [path]);
  if (result.exitCode != 0) throw StateError('Failed to hash file');
  return (result.stdout as String).split(' ').first;
}
