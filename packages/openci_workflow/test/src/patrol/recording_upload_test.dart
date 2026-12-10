import 'dart:convert';
import 'dart:io';

import 'package:openci_workflow/src/patrol/recording_upload.dart';
import 'package:test/test.dart';

void main() {
  test('requests a URL per MP4 and uploads each recording', () async {
    final dir = await Directory.systemTemp.createTemp();
    addTearDown(() => dir.delete(recursive: true));
    await File('${dir.path}/one.mp4').writeAsBytes([1]);
    await File('${dir.path}/two.mp4').writeAsBytes([2, 3]);
    await File('${dir.path}/log.txt').writeAsString('skip');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final origin = 'http://127.0.0.1:${server.port}';
    final sizes = <int>[];
    final uploads = <List<int>>[];
    server.listen((request) async {
      final bytes = await request.expand((chunk) => chunk).toList();
      if (request.uri.path == '/sign') {
        expect(request.method, 'POST');
        expect(request.headers.value('authorization'), 'Bearer test');
        final size = jsonDecode(utf8.decode(bytes))['size'] as int;
        sizes.add(size);
        request.response.write(
          jsonEncode({
            'url': '$origin/upload/$size',
            'previewUrl': '$origin/watch/$size',
          }),
        );
      } else {
        expect(request.method, 'PUT');
        expect(request.uri.path, '/upload/${bytes.length}');
        expect(request.headers.value('authorization'), isNull);
        uploads.add(bytes);
      }
      await request.response.close();
    });
    final previews = await uploadPatrolRecordings(
      dir,
      environment: {
        'OPENCI_RECORDING_URL': '$origin/sign',
        'OPENCI_RECORDING_TOKEN': 'test',
      },
    );
    expect(previews, unorderedEquals(['$origin/watch/1', '$origin/watch/2']));
    expect(sizes, unorderedEquals([1, 2]));
    expect(
      uploads,
      unorderedEquals([
        [1],
        [2, 3],
      ]),
    );
  });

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
