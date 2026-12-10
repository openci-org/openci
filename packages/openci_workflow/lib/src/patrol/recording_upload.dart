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
