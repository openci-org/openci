import 'dart:io';

import 'package:http/http.dart' as http;

import 'cache_client.dart';
import 'cache_file.dart';

/// Publish one immutable entry. An existing key wins without a retry.
Future<bool> saveCacheFile({
  required CacheClient client,
  required String key,
  required File source,
  Duration? timeout,
}) async {
  if (!CacheClient.isValidKey(key)) return false;
  try {
    final type = await FileSystemEntity.type(source.path, followLinks: false);
    if (type != FileSystemEntityType.file) return false;
    final size = await source.length();

    // The producer may change the file while the guest is signing its digest.
    return await withStagedCacheFile(
      directory: Directory.systemTemp,
      bytes: source.openRead(),
      size: size,
      onReady: (file, digest) async {
        final signed = await client.requestSave(
          key,
          size: size,
          sha256: digest,
        );
        if (signed == null) return false;
        // Sending to the self-hosted proxy includes the full file transfer.
        final limit =
            timeout ??
            (client.usesSupabase
                ? const Duration(minutes: 3)
                : const Duration(seconds: 60));
        return _upload(_FileUpload(signed, file, size), limit);
      },
    );
  } on Exception {
    // A failed upload must not fail the build or reveal the signed URL.
    return false;
  }
}

Future<bool> _upload(_FileUpload request, Duration timeout) async {
  final storage = http.Client();
  try {
    final response = await storage.send(request).timeout(timeout);
    return response.statusCode == 200;
  } finally {
    storage.close();
  }
}

/// Start reading only when the HTTP client consumes the request body.
final class _FileUpload extends http.BaseRequest {
  _FileUpload(SignedCacheRequest signed, this.file, int size)
    : super(signed.method, signed.url) {
    followRedirects = false;
    contentLength = size;
    headers.addAll(signed.headers);
  }

  final File file;

  @override
  http.ByteStream finalize() {
    super.finalize();
    return http.ByteStream(file.openRead());
  }
}
