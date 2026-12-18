import 'dart:io';

import 'package:http/http.dart' as http;

import 'cache_client.dart';
import 'cache_file.dart';

/// A miss, failed transfer or invalid entry leaves the destination untouched.
Future<bool> restoreCacheFile({
  required CacheClient client,
  required String key,
  required File destination,
  Duration timeout = const Duration(seconds: 60),
}) async {
  final signed = await client.requestRestore(key);
  if (signed == null) return false;

  final storage = http.Client();
  try {
    final request = http.Request(signed.method, signed.url)
      ..followRedirects = false
      ..headers.addAll(signed.headers);
    final response = await storage.send(request).timeout(timeout);
    if (response.statusCode != 200) return false;

    final size = int.tryParse(
      response.headers['content-length'] ?? '',
      radix: 10,
    );
    final checksum = response.headers['x-amz-meta-sha256'];
    if (size == null || checksum == null || checksum.length != 64) return false;

    // A sibling temporary file allows an atomic rename after verification.
    return await withStagedCacheFile(
      directory: destination.parent,
      bytes: response.stream.timeout(timeout),
      size: size,
      onReady: (file, digest) async {
        if (digest != checksum) return false;
        await file.rename(destination.path);
        return true;
      },
    );
  } on Exception {
    // A cache failure must not fail the build or log a signed URL.
    return false;
  } finally {
    storage.close();
  }
}
