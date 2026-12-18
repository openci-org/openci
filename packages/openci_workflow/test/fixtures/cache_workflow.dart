import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openci_workflow/openci_workflow.dart';

const _key = 'base-v1';
const _path = 'build/base.apk';
const _url =
    'https://account.r2.cloudflarestorage.com/file?X-Amz-Signature=test';

Future<void> main(List<String> args) async {
  final ci = await OpenCI.init(
    workflowName: 'Cache probe',
    ciTriggers: [],
    workspacePath: args.single,
    currentWorkingDirectory: 'app',
  );
  final CacheCI cache = ci.cache;
  final source = File('${args.single}/app/$_path');
  final restored = File('${args.single}/restored.apk');
  final methods = <String>[];
  http.Request? stored;

  await http.runWithClient(
    () async {
      final first = await cache.restore(key: _key, path: _path);
      await source.create(recursive: true);
      await source.writeAsString('base');
      final saved = await cache.save(key: _key, path: _path);
      await source.delete();
      final hit = await cache.restore(key: _key, path: _path);
      final absolute = await cache.restore(key: _key, path: restored.path);
      stdout.writeln(jsonEncode([first, saved, hit, absolute, methods]));
    },
    () => MockClient((request) async {
      methods.add(request.method);
      if (request.method == 'POST') {
        final input = jsonDecode(request.body);
        final save = input['operation'] == 'save';
        return http.Response(
          jsonEncode({
            'method': save ? 'PUT' : 'GET',
            'url': _url,
            'headers': {
              if (save) ...{
                'content-length': input['size'].toString(),
                'if-none-match': '*',
                'x-amz-meta-sha256': input['sha256'],
              },
            },
          }),
          200,
        );
      }
      if (request.method == 'PUT') {
        stored = request;
        return http.Response('', 200);
      }
      final file = stored;
      if (file == null) return http.Response('', 404);
      return http.Response.bytes(file.bodyBytes, 200, headers: file.headers);
    }),
  );
}
