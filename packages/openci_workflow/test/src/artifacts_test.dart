import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:openci_workflow/openci_workflow.dart';
import 'package:test/test.dart';

void main() {
  test(
    'uploads a named immutable artifact with a digest and follows no redirects',
    () async {
      final dir = await Directory.systemTemp.createTemp('artifact');
      addTearDown(() => dir.delete(recursive: true));
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final token = 'b' * 64;
      final uploader = Artifacts(
        dir.path,
        environment: {
          'OPENCI_ARTIFACT_URL': 'http://127.0.0.1:${server.port}/files',
          'OPENCI_ARTIFACT_TOKEN': token,
        },
      );
      final bytes = [1, 2, 3];
      await File('${dir.path}/app').writeAsBytes(bytes);
      var seen = 0;
      server.listen(
        expectAsync1((HttpRequest req) async {
          expect(req.method, 'PUT');
          expect(req.uri.queryParameters, {'name': 'app.zip'});
          expect(req.headers.value('authorization'), 'Bearer $token');
          expect(
            req.headers.value('x-genuineci-sha256'),
            sha256.convert(bytes).toString(),
          );
          expect(req.contentLength, bytes.length);
          expect(await req.expand((e) => e).toList(), bytes);
          if (++seen == 2) {
            req.response.statusCode = 307;
            req.response.headers.set('location', '/redirect');
          }
          await req.response.close();
        }, count: 2),
      );
      await uploader.upload('app', name: 'app.zip');
      await expectLater(
        uploader.upload('app', name: 'app.zip'),
        throwsA(isA<HttpException>()),
      );
      await expectLater(
        uploader.upload('app', name: '../bad'),
        throwsArgumentError,
      );
      await expectLater(
        Artifacts(dir.path, environment: {}).upload('app'),
        throwsStateError,
      );
    },
  );
}
