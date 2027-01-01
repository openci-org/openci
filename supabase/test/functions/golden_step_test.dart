import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

import '../../functions/build-worker/golden_step.dart';

void main() {
  late Directory dir;
  late Directory root;
  late File archive;
  late File result;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('golden');
    root = await Directory('${dir.path}/src').create();
    archive = File('${dir.path}/input.gz');
    result = File('${dir.path}/result.json');
  });
  tearDown(() => dir.delete(recursive: true));
  Future<String> write(String path) async {
    final data = gzip.encode(
      utf8.encode(
        jsonEncode({
          'version': 1,
          'base': null,
          'files': [
            {
              'path': path,
              'data': base64Encode(utf8.encode('name: sample')),
              'executable': false,
            },
          ],
        }),
      ),
    );
    await archive.writeAsBytes(data);
    return sha256.convert(data).toString();
  }

  test(
    'restores a full snapshot and only returns changed golden images',
    () async {
      await restore(root, archive, await write('app/pubspec.yaml'));
      const png =
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/FFkAAAAASUVORK5CYII=';
      final images = await Directory(
        '${root.path}/app/test/goldens',
      ).create(recursive: true);
      await File('${images.path}/same.png').writeAsBytes(base64Decode(png));
      final commands = <List<String>>[];
      await render(root, 'app', result, (args, cwd) async {
        commands.add(args);
        expect(cwd.path, '${root.path}/app');
        if (args.contains('--update-goldens')) {
          await File('${images.path}/new.png').writeAsBytes(base64Decode(png));
        }
      });
      expect(commands, [
        ['flutter', 'pub', 'get'],
        ['flutter', 'test', '--no-pub', '--update-goldens'],
      ]);
      final json = jsonDecode(await result.readAsString());
      expect(json['files'], [
        {
          'path': 'test/goldens/new.png',
          'data': png,
          'sha256': sha256.convert(base64Decode(png)).toString(),
        },
      ]);
    },
  );
  test('rejects checksum mismatches, path escapes and symlinks', () async {
    await write('app/pubspec.yaml');
    await expectLater(restore(root, archive, 'a' * 64), throwsFormatException);
    await Link('${root.path}/other').create(dir.path);
    for (final path in ['../bad', 'other/bad', '.git/config']) {
      await expectLater(
        restore(root, archive, await write(path)),
        throwsFormatException,
      );
    }
    expect(File('${dir.path}/bad').existsSync(), isFalse);
  });
  test(
    'accepts bounded chunked downloads and rejects missing or partial snapshots',
    () async {
      Stream<List<int>> chunks() => Stream.fromIterable([
        [1, 2],
        [3],
      ]);
      await receiveSnapshot(chunks(), -1, archive);
      expect(await archive.readAsBytes(), [1, 2, 3]);
      for (final length in [0, 4, 130 * 1024 * 1024]) {
        await expectLater(
          receiveSnapshot(chunks(), length, archive),
          throwsFormatException,
        );
      }
      await expectLater(
        receiveSnapshot(const Stream.empty(), -1, archive),
        throwsFormatException,
      );
    },
  );
}
