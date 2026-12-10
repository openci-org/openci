import 'dart:io';

import 'package:openci_workflow/src/patrol/recording_upload.dart';
import 'package:test/test.dart';

void main() {
  for (final status in [200, 403]) {
    test('PUTs one recording and handles HTTP $status', () async {
      final dir = await Directory.systemTemp.createTemp();
      addTearDown(() => dir.delete(recursive: true));
      final bytes = [0, 255, 42];
      final mp4 = await File('${dir.path}/test.mp4').writeAsBytes(bytes);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final url = Uri.parse(
        'http://127.0.0.1:${server.port}/video.mp4?signature=test',
      );
      final received = server.first.then((request) async {
        final body = await request.expand((chunk) => chunk).toList();
        request.response.statusCode = status;
        await request.response.close();
        expect(request.method, 'PUT');
        expect(request.uri.toString(), '/video.mp4?signature=test');
        expect(request.headers.contentType?.mimeType, 'video/mp4');
        expect(request.headers.contentLength, bytes.length);
        expect(request.headers.value('x-goog-if-generation-match'), '0');
        expect(body, bytes);
      });
      final upload = uploadPatrolRecording(mp4, url);
      if (status == 200) {
        await upload;
      } else {
        await expectLater(
          upload,
          throwsA(
            isA<HttpException>().having(
              (e) => e.message,
              'message',
              contains('403'),
            ),
          ),
        );
      }
      await received;
    });
  }
}
