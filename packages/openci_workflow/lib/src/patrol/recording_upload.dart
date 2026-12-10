import 'dart:convert';
import 'dart:io';

Future<void> uploadPatrolRecording(File mp4, Uri signedUrl) async {
  final client = HttpClient();
  try {
    final request = await client.putUrl(signedUrl);
    request.followRedirects = false;
    request.headers.contentType = ContentType('video', 'mp4');
    request.headers.set('x-goog-if-generation-match', '0');
    request.contentLength = await mp4.length();
    await request.addStream(mp4.openRead());
    final response = await request.close();
    await response.drain<void>();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpException(
        'Recording upload failed (HTTP ${response.statusCode}).',
      );
    }
  } finally {
    client.close(force: true);
  }
}

Future<List<String>> uploadPatrolRecordings(
  Directory directory, {
  Map<String, String>? environment,
}) async {
  final env = environment ?? Platform.environment;
  final endpoint = env['OPENCI_RECORDING_URL'];
  final token = env['OPENCI_RECORDING_TOKEN'];
  if (endpoint == null && token == null) return const [];
  if (endpoint == null || token == null || endpoint.isEmpty || token.isEmpty) {
    throw StateError('Incomplete Patrol recording upload configuration.');
  }

  final client = HttpClient();
  final previews = <String>[];
  var failures = 0;
  try {
    await for (final file in directory.list(
      recursive: true,
      followLinks: false,
    )) {
      if (file is! File || !file.path.toLowerCase().endsWith('.mp4')) continue;
      try {
        final request = await client.postUrl(Uri.parse(endpoint));
        request.followRedirects = false;
        request.headers.contentType = ContentType.json;
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
        request.write(jsonEncode({'size': await file.length()}));
        final response = await request.close();
        if (response.statusCode != HttpStatus.ok) {
          await response.drain<void>();
          throw HttpException('Recording URL request failed.');
        }
        final body = jsonDecode(await utf8.decoder.bind(response).join());
        await uploadPatrolRecording(file, Uri.parse(body['url'] as String));
        if (body['previewUrl'] case final String url) previews.add(url);
      } catch (_) {
        // HTTP errors may include the signed URL. Keep it out of workflow logs.
        failures++;
      }
    }
  } finally {
    client.close(force: true);
  }
  if (failures > 0) {
    throw StateError('Failed to upload $failures Patrol recording(s).');
  }
  return previews;
}
