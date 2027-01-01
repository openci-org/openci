import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openci_cli_plus/openci_cli_plus.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  const goldenPath = 'test/page/goldens/login.png';
  final png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/FFkAAAAASUVORK5CYII=',
  );
  late Directory temp;
  late Directory root;
  late File source;
  late File golden;
  late CredentialStore credentials;
  late List<String> actions;
  late List<String> requestIds;
  late String status;
  late bool editDuringRun;
  late MockClient client;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('openci-golden-command-');
    root = await Directory(p.join(temp.path, 'repo')).create();
    source = File(p.join(root.path, 'pubspec.yaml'));
    await source.writeAsString('name: sample');
    golden = File(p.join(root.path, goldenPath));
    await golden.parent.create(recursive: true);
    await golden.writeAsString('original');
    for (final args in [
      ['init', '-q'],
      ['remote', 'add', 'origin', 'https://github.com/example/app.git'],
      ['add', 'pubspec.yaml'],
    ]) {
      final result = await Process.run(
        'git',
        args,
        workingDirectory: root.path,
      );
      expect(result.exitCode, 0);
    }
    credentials = CredentialStore(
      customFilePath: p.join(temp.path, 'auth.json'),
    );
    await credentials.saveProfile(
      'test',
      AuthProfile(
        authType: 'supabase',
        token: 'test-token',
        teamId: 'team',
        supabasePublishableKey: 'sb_publishable_test',
        expiresAt: DateTime.now().add(const Duration(hours: 1)),
      ),
    );
    actions = [];
    requestIds = [];
    status = 'SUCCESS';
    editDuringRun = false;
    client = MockClient((request) async {
      const id = 'aaaaaaaa-0000-0000-0000-000000000000';
      if (request.method != 'POST') {
        expect(request.url.queryParameters['file'], id);
        expect(request.headers['Authorization'], 'Bearer test-token');
        expect(request.followRedirects, isFalse);
        if (request.method == 'PUT') {
          expect(
            request.headers['x-genuineci-sha256'],
            sha256.convert(request.bodyBytes).toString(),
          );
          final tree = jsonDecode(utf8.decode(gzip.decode(request.bodyBytes)));
          expect(tree['files'], hasLength(2));
          actions.add('put');
          return http.Response('', 200);
        }
        actions.add('get');
        if (editDuringRun) await source.writeAsString('name: edited');
        final bytes = utf8.encode(
          jsonEncode({
            'version': 1,
            'files': [
              {
                'path': goldenPath,
                'sha256': sha256.convert(png).toString(),
                'data': base64Encode(png),
              },
            ],
          }),
        );
        return http.Response.bytes(
          bytes,
          200,
          headers: {'x-genuineci-sha256': sha256.convert(bytes).toString()},
        );
      }
      expect(request.url.path, '/functions/v1/build-artifacts');
      expect(request.headers['Authorization'], 'Bearer test-token');
      final data = jsonDecode(request.body) as Map;
      expect(data['repository'], 'example/app');
      expect(data['teamId'], 'team');
      final action = data['action'] as String;
      actions.add(action);
      if (action != 'prepare') requestIds.add(data['requestId'] as String);
      final result = switch (action) {
        'prepare' => {'uid': 'user', 'base': null},
        'upload' => {'url': id},
        'start' => {'id': 'test-job'},
        'status' => {'id': 'test-job', 'status': status, 'url': id},
        _ => fail('Unexpected action $action'),
      };
      return http.Response(jsonEncode(result), 200);
    });
  });
  tearDown(() => temp.delete(recursive: true));

  Future<int?> run() => http.runWithClient(
    () => OpenCICommandRunner(
      completionCredentialStore: credentials,
      hasTerminal: false,
    ).run(['--update-goldens', '--dir', root.path]),
    () => client,
  );

  test(
    'Cloud billing can stop a Golden update before any snapshot is sent',
    () async {
      await credentials.saveProfile(
        'test',
        AuthProfile(
          authType: 'supabase',
          token: 'test-token',
          teamId: 'aaaaaaaa-0000-0000-0000-000000000000',
          serverUrl: 'https://ci.example.test',
          supabasePublishableKey: 'sb_publishable_local',
          expiresAt: DateTime.now().add(const Duration(hours: 1)),
        ),
      );
      client = MockClient((request) async {
        expect(request.method, 'POST');
        final action = jsonDecode(request.body)['action'] as String;
        actions.add(action);
        return http.Response(switch (action) {
          'prepare' => '{"uid":"self","base":null}',
          'upload' => '{"status":"CARD_REQUIRED"}',
          _ => fail('A missing card should prevent any work'),
        }, 200);
      });
      expect(await run(), 1);
      expect(actions, ['prepare', 'upload']);
      expect(await golden.readAsString(), 'original');
    },
  );

  test(
    'Supabase sends the full snapshot and receives verified PNGs on the selected host',
    () async {
      const id = 'aaaaaaaa-0000-0000-0000-000000000000';
      await credentials.saveProfile(
        'test',
        AuthProfile(
          authType: 'supabase',
          token: 'fresh-token',
          teamId: id,
          serverUrl: 'https://ci.example.test',
          supabasePublishableKey: 'sb_publishable_local',
          expiresAt: DateTime.now().add(const Duration(hours: 1)),
        ),
      );
      client = MockClient((request) async {
        expect(request.followRedirects, isFalse);
        expect(request.url.host, 'ci.example.test');
        expect(request.url.path, '/functions/v1/build-artifacts');
        expect(request.headers['Authorization'], 'Bearer fresh-token');
        expect(request.headers['apikey'], 'sb_publishable_local');
        if (request.method == 'POST') {
          final data = jsonDecode(request.body);
          final action = data['action'];
          actions.add(action as String);
          return http.Response(
            jsonEncode(switch (action) {
              'prepare' => {'uid': 'self', 'base': null},
              'upload' => {'url': id},
              'start' => {'id': 'job'},
              'status' => {'id': 'job', 'status': 'SUCCESS', 'url': id},
              _ => fail('Unexpected action'),
            }),
            200,
          );
        }
        expect(request.url.queryParameters, {'file': id});
        if (request.method == 'PUT') {
          actions.add('put');
          expect(
            request.headers['x-genuineci-sha256'],
            sha256.convert(request.bodyBytes).toString(),
          );
          final snapshot = jsonDecode(
            utf8.decode(gzip.decode(request.bodyBytes)),
          );
          expect(snapshot['base'], isNull);
          return http.Response('', 201);
        }
        actions.add('get');
        final result = utf8.encode(
          jsonEncode({
            'version': 1,
            'files': [
              {
                'path': goldenPath,
                'sha256': sha256.convert(png).toString(),
                'data': base64Encode(png),
              },
            ],
          }),
        );
        return http.Response.bytes(
          result,
          200,
          headers: {'x-genuineci-sha256': sha256.convert(result).toString()},
        );
      });
      expect(await run(), 0);
      expect(actions, ['prepare', 'upload', 'put', 'start', 'status', 'get']);
      expect(await golden.readAsBytes(), png);
    },
  );

  test(
    'the public flag resumes the same job and writes its verified PNG',
    () async {
      status = 'CARD_REQUIRED';
      expect(await run(), 1);
      expect(await golden.readAsString(), 'original');
      status = 'SUCCESS';
      expect(await run(), 0);
      expect(actions, [
        'prepare',
        'upload',
        'put',
        'start',
        'status',
        'prepare',
        'status',
        'get',
      ]);
      expect(requestIds.toSet(), hasLength(1));
      expect(await golden.readAsBytes(), png);
    },
  );

  test(
    'an edit during rendering preserves local files and starts a new job on retry',
    () async {
      editDuringRun = true;
      expect(await run(), 1);
      expect(await golden.readAsString(), 'original');
      expect(await source.readAsString(), 'name: edited');
      editDuringRun = false;
      expect(await run(), 0);
      expect(requestIds.toSet(), hasLength(2));
      expect(await golden.readAsBytes(), png);
    },
  );
}
