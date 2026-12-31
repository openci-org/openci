import 'dart:io';

import 'cache_client.dart';
import 'cache_restore.dart';

/// Use a worker-pinned helper while a VM image still has an older binary.
/// A missing or invalid download declines Lightning before the build starts.
Future<bool> withLightningHelper({
  required CacheClient client,
  required String installed,
  required String? sha256,
  required Future<bool> Function(String) run,
}) async {
  if (!client.usesSupabase || sha256 == null) return run(installed);

  Directory? directory;
  try {
    directory = await Directory.systemTemp.createTemp('lightning-');
    final file = File('${directory.path}/helper');
    final verified = await restoreCacheFile(
      client: client,
      key: 'lightning-helper-v1-$sha256',
      destination: file,
      expectedSha256: sha256,
    );
    if (!verified) return false;
    final chmod = await Process.run('/bin/chmod', ['700', file.path]);
    if (chmod.exitCode != 0) return false;
    return await run(file.path);
  } on IOException {
    return false;
  } finally {
    await directory?.delete(recursive: true);
  }
}
