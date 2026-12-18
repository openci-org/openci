import 'dart:io';

import 'package:crypto/crypto.dart';

import 'cache_client.dart';

/// Hash exactly the bytes staged on disk, with backpressure on the input.
Future<bool> withStagedCacheFile({
  required Directory directory,
  required Stream<List<int>> bytes,
  required int size,
  required Future<bool> Function(File file, String digest) onReady,
}) async {
  if (size < 1 || size > CacheClient.maxSize) return false;
  await directory.create(recursive: true);
  final temporary = await directory.createTemp('.openci-cache-');
  try {
    final file = File('${temporary.path}/data');
    final output = await file.open(mode: FileMode.write);
    var received = 0;
    final Digest digest;
    try {
      final written = bytes.asyncMap((chunk) async {
        received += chunk.length;
        if (received > size) throw const FormatException('Excess cache data');
        await output.writeFrom(chunk);
        return chunk;
      });
      digest = await sha256.bind(written).single;
    } finally {
      await output.close();
    }
    if (received != size) return false;
    return await onReady(file, digest.toString());
  } finally {
    await temporary.delete(recursive: true);
  }
}
