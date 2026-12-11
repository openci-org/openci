import 'dart:io';

import 'package:openci_workflow/src/patrol/create_patrol_env.dart';
import 'package:test/test.dart';

void main() {
  late Directory project;
  late File envFile;

  setUp(() async {
    project = await Directory.systemTemp.createTemp('patrol-env-test-');
    envFile = File.fromUri(project.uri.resolve('.patrol.env'));
    addTearDown(() => project.delete(recursive: true));
  });

  test('writes quoted defines in the project root', () async {
    await createPatrolEnv(project.path, {'USER': 'tester', 'TOKEN': 'a # b=c'});
    expect(await envFile.readAsLines(), ['USER="tester"', 'TOKEN="a # b=c"']);
  });

  test('empty env creates no file', () async {
    await createPatrolEnv(project.path, {});
    expect(await envFile.exists(), isFalse);
  });

  test('throws FileSystemException if .patrol.env already exists', () async {
    await envFile.writeAsString('USER=original');
    await expectLater(
      createPatrolEnv(project.path, {'USER': 'new'}),
      throwsA(isA<FileSystemException>()),
    );
    expect(await envFile.readAsString(), 'USER=original');
  });

  test('throws StateError for an empty value', () async {
    await expectLater(
      createPatrolEnv(project.path, {'USER': 'tester', 'TOKEN': ''}),
      throwsStateError,
    );
    expect(await envFile.exists(), isFalse);
  });

  test('throws ArgumentError for a value containing a line feed', () async {
    await expectLater(
      createPatrolEnv(project.path, {'USER': 'tester', 'TOKEN': 'one\ntwo'}),
      throwsArgumentError,
    );
    expect(await envFile.exists(), isFalse);
  });

  test(
    'throws ArgumentError for a value containing a carriage return',
    () async {
      await expectLater(
        createPatrolEnv(project.path, {'USER': 'tester', 'TOKEN': 'one\rtwo'}),
        throwsArgumentError,
      );
      expect(await envFile.exists(), isFalse);
    },
  );
}
