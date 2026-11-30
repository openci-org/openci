import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:openci_cli_plus/src/goldens/apply_result.dart';
import 'package:openci_cli_plus/src/goldens/workspace.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory root;
  late GoldenWorkspace workspace;
  late String head;
  File file(String name) => File(p.join(root.path, name));
  Future<void> write(String name, String value) async {
    final f = file(name);
    await f.parent.create(recursive: true);
    await f.writeAsString(value);
  }

  Future<String> git(List<String> arguments) async {
    final result = await Process.run(
      'git',
      arguments,
      workingDirectory: root.path,
    );
    expect(result.exitCode, 0, reason: result.stderr as String);
    return (result.stdout as String).trim();
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('goldens-workspace-');
    await git(['init', '-q']);
    await git(['remote', 'add', 'origin', 'git@github.com:example/app.git']);
    await write('apps/ui/pubspec.yaml', 'name: ui');
    await write('lib/theme.dart', 'base');
    await write('removed.txt', 'removed');
    await write('.gitignore', 'private.config\n');
    await write('.fvmrc', '{"flutter":"3.47.8"}');
    await git(['add', '.']);
    await git([
      '-c',
      'user.name=Test',
      '-c',
      'user.email=test@example.com',
      '-c',
      'commit.gpgsign=false',
      'commit',
      '-qm',
      'base',
    ]);
    head = await git(['rev-parse', 'HEAD']);
    workspace = await GoldenWorkspace.open(
      Directory(p.join(root.path, 'apps/ui')),
    );
  });
  tearDown(() => root.delete(recursive: true));

  test(
    'snapshots the final working tree, including binary additions, renames and removals',
    () async {
      await write('lib/theme.dart', 'staged');
      await git(['add', 'lib/theme.dart']);
      await write('lib/theme.dart', 'unstaged');
      await file('removed.txt').rename(file('new name.txt').path);
      await file('apps/ui/logo.png').writeAsBytes([0, 255, 128]);
      await write('private.config', 'ignored');
      await write('.env', 'local');
      await write('.dart_tool/openci-goldens/cache', 'session');
      final index = await git(['write-tree']);
      final snapshot = await workspace.snapshot(head);
      final json =
          jsonDecode(utf8.decode(gzip.decode(snapshot.compressed))) as Map;
      final files = {
        for (final entry in json['files'] as List) entry['path']: entry,
      };
      expect(workspace.repository, 'example/app');
      expect(workspace.package, 'apps/ui');
      expect(workspace.flutterVersion, '3.47.8');
      expect(json['base'], head);
      expect(
        files.keys,
        unorderedEquals([
          '.fvmrc',
          '.gitignore',
          'apps/ui/pubspec.yaml',
          'lib/theme.dart',
          'new name.txt',
          'apps/ui/logo.png',
        ]),
      );
      expect(files['apps/ui/pubspec.yaml']['data'], isNull);
      expect(base64Decode(files['apps/ui/logo.png']['data'] as String), [
        0,
        255,
        128,
      ]);
      expect(
        utf8.decode(base64Decode(files['lib/theme.dart']['data'] as String)),
        'unstaged',
      );
      expect(await git(['write-tree']), index);
      expect((await workspace.snapshot(head)).digest, snapshot.digest);
      final full = await workspace.snapshot('a' * 40);
      expect(full.base, isNull);
      final complete = jsonDecode(utf8.decode(gzip.decode(full.compressed)));
      expect(
        (complete['files'] as List).every((e) => e['data'] != null),
        isTrue,
      );
    },
  );

  test('uses the working tree when an indexed file changes type', () async {
    await file('removed.txt').delete();
    await write('removed.txt/new.txt', 'file became directory');
    await file('lib/theme.dart').delete();
    await Directory(p.join(root.path, 'lib')).delete();
    await write('lib', 'directory became file');
    final snapshot = await workspace.snapshot(head);
    final manifest = jsonDecode(utf8.decode(gzip.decode(snapshot.compressed)));
    final files = [for (final e in manifest['files'] as List) e['path']];
    expect(files, containsAll(['removed.txt/new.txt', 'lib']));
    expect(files, isNot(contains('removed.txt')));
    expect(files, isNot(contains('lib/theme.dart')));
  });

  test('refuses symbolic links outside the repository', () async {
    await Link(p.join(root.path, 'linked')).create(Directory.systemTemp.path);
    await expectLater(workspace.snapshot(null), throwsFormatException);
  });

  final png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/FFkAAAAASUVORK5CYII=',
  );
  Map<String, Object> entry(String name) => {
    'path': name,
    'sha256': sha256.convert(png).toString(),
    'data': base64Encode(png),
  };
  List<int> manifest(List<Map<String, Object>> files) =>
      utf8.encode(jsonEncode({'version': 1, 'files': files}));

  test('verifies the whole result before replacing baselines', () async {
    const first = 'test/widget/goldens/ci/one.png';
    const second = 'test/goldens/two.png';
    await write('apps/ui/$first', 'original');
    final before = (await workspace.snapshot(null)).baselines;
    for (final bad in [
      entry('../outside.png'),
      entry('test/assets/icon.png'),
      {...entry(second), 'sha256': 'wrong'},
    ]) {
      await expectLater(
        applyGoldenResult(
          workspace.packageDirectory,
          before,
          manifest([entry(first), bad]),
        ),
        throwsFormatException,
      );
      expect(await file('apps/ui/$first').readAsString(), 'original');
    }
    final paths = await applyGoldenResult(
      workspace.packageDirectory,
      before,
      manifest([entry(first), entry(second)]),
    );
    expect(paths, [first, second]);
    expect(await file('apps/ui/$second').readAsBytes(), png);
    await write('apps/ui/$first', 'concurrent edit');
    await expectLater(
      applyGoldenResult(
        workspace.packageDirectory,
        before,
        manifest([entry(first)]),
      ),
      throwsFormatException,
    );
    expect(await file('apps/ui/$first').readAsString(), 'concurrent edit');
  });
}
