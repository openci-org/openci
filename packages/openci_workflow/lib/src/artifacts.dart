import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// Immutable, team-readable files belonging to this build run.
class Artifacts {
  Artifacts(this._directory, {Map<String, String>? environment})
    : _environment = environment ?? Platform.environment;

  final String _directory;
  final Map<String, String> _environment;

  /// Uploads [path] from the workflow directory, using its basename by default.
  /// The runner provides a short-lived upload capability on trusted runs.
  Future<void> upload(String path, {String? name}) async {
    final url = Uri.tryParse(_environment['OPENCI_ARTIFACT_URL'] ?? '');
    final token = _environment['OPENCI_ARTIFACT_TOKEN'] ?? '';
    if (url == null ||
        url.host.isEmpty ||
        url.userInfo.isNotEmpty ||
        url.hasFragment ||
        url.hasQuery ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(token) ||
        (url.scheme != 'https' &&
            !(url.scheme == 'http' && url.host == '127.0.0.1'))) {
      throw StateError('Artifact uploads are unavailable for this run.');
    }
    final filename = name ?? p.basename(path);
    if (!RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_.-]{0,127}$').hasMatch(filename)) {
      throw ArgumentError('Invalid artifact name.');
    }
    final directory = await Directory(_directory).resolveSymbolicLinks();
    final file = File(
      await File(p.join(directory, path)).resolveSymbolicLinks(),
    );
    if (!p.isWithin(directory, file.path) || !await file.exists()) {
      throw ArgumentError('Artifact must be a file in the workflow directory.');
    }
    final bytes = await file.length();
    if (bytes < 1 || bytes > 256 * 1024 * 1024) {
      throw ArgumentError('Artifact size must be between 1 byte and 256 MiB.');
    }
    final digest = await sha256.bind(file.openRead()).single;
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 30);
    try {
      final req = await client.putUrl(
        url.replace(queryParameters: {'name': filename}),
      );
      req.followRedirects = false;
      req.contentLength = bytes;
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      req.headers.set('x-genuineci-sha256', digest.toString());
      await req.addStream(file.openRead());
      final response = await req.close();
      await response.drain<void>();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException(
          'Artifact upload failed (HTTP ${response.statusCode}).',
        );
      }
    } finally {
      client.close(force: true);
    }
  }
}
