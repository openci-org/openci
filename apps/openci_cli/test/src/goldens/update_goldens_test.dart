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
        authType: 'firebase',
        token: 'test-token',
        teamId: 'team',
        firebaseProjectId: 'demo-test',
        expiresAt: DateTime.now().add(const Duration(hours: 1)),
      ),
    );
    actions = [];
    requestIds = [];
    status = 'SUCCESS';
    editDuringRun = false;
    client = MockClient((request) async {
      if (request.url.host == 'storage.googleapis.com') {
        expect(request.headers, isNot(contains('authorization')));
        expect(request.followRedirects, isFalse);
        if (request.method == 'PUT') {
          expect(request.headers['x-goog-if-generation-match'], '0');
          final tree = jsonDecode(utf8.decode(gzip.decode(request.bodyBytes)));
          expect(tree['files'], hasLength(2));
          actions.add('put');
          return http.Response('', 200);
        }
        actions.add('get');
        if (editDuringRun) await source.writeAsString('name: edited');
        return http.Response(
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
          200,
        );
      }
      expect(request.url.path, '/goldenUpdates');
      expect(request.headers['Authorization'], 'Bearer test-token');
      final data = jsonDecode(request.body)['data'] as Map;
      expect(data['repository'], 'example/app');
      expect(data['teamId'], 'team');
      final action = data['action'] as String;
      actions.add(action);
      if (action != 'prepare') requestIds.add(data['requestId'] as String);
      final result = switch (action) {
        'prepare' => {'uid': 'user', 'base': null},
        'upload' => {'url': 'https://storage.googleapis.com/test/source'},
        'start' => {'id': 'test-job'},
        'status' => {
          'id': 'test-job',
          'status': status,
          'url': 'https://storage.googleapis.com/test/result',
        },
        _ => fail('Unexpected action $action'),
      };
      return http.Response(jsonEncode({'result': result}), 200);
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
