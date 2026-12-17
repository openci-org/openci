import 'dart:io';

import 'package:openci_workflow/openci_workflow.dart';
import 'package:openci_workflow/src/apksim.dart';
import 'package:test/test.dart';

void main() {
  group('Android integration test APK', () {
    late Directory root;
    late OpenCI ci;
    setUp(() async {
      root = await Directory.systemTemp.createTemp('integration test ');
      await Directory(
        '${root.path}/app/integration_test',
      ).create(recursive: true);
      ci = OpenCI(
        workflowName: 'test',
        ciTriggers: const [],
        workspacePath: root.path,
        currentWorkingDirectory: 'app',
        context: const LocalContext(),
      );
    });
    tearDown(() => root.delete(recursive: true));

    test('rejects local execution', () async {
      await expectLater(
        ci.runIntegrationTest(target: 'test.dart'),
        throwsStateError,
      );
    });

    test('opting out of runner CA bundling needs no assets', () async {
      final apk = await buildApk(
        ci,
        project: ci.resolveWorkingDirectory(ci.currentWorkingDirectory),
        target: 'test.dart',
        secrets: const [],
        bundleRunnerCa: false,
        flutter: '/usr/bin/true',
      );
      expect(
        apk,
        '${root.path}/app/build/app/outputs/flutter-apk/app-debug.apk',
      );
    });

    test(
      'preserves flavor casing for Flutter and lowercases the APK name',
      () async {
        final app = '${root.path}/app';
        final flutter = await File('$app/flutter').writeAsString(r'''#!/bin/sh
set -eu
test "$8" = "--flavor"
test "$9" = "demoProd"
''');
        await Process.run('chmod', ['700', flutter.path]);
        final apk = await buildApk(
          ci,
          project: app,
          target: 'test.dart',
          flavor: 'demoProd',
          secrets: const [],
          bundleRunnerCa: false,
          flutter: flutter.path,
        );
        expect(
          apk,
          '$app/build/app/outputs/flutter-apk/app-demoprod-debug.apk',
        );
      },
    );

    test('restores assets and deletes defines on build failure', () async {
      final app = '${root.path}/app';
      final pubspec = File('$app/pubspec.yaml');
      const original = 'flutter:\n  assets:\n    - existing.txt\n';
      await pubspec.writeAsString(original);
      final ca = await File('$app/roots').writeAsString('test');
      final flutter = await File('$app/flutter').writeAsString(r'''#!/bin/sh
set -eu
test "$7" = "integration_test/a b.dart"
test "$9" = "--dart-define=APKSIM_CA_ASSET=integration_test/runner-ca.crt"
grep -q runner-ca.crt pubspec.yaml
cmp roots integration_test/runner-ca.crt
defines="${8#--dart-define-from-file=}"
test -s "$defines"
printf '%s' "$defines" > defines-path
exit 42
''');
      await Process.run('chmod', ['700', flutter.path]);
      await expectLater(
        buildApk(
          ci,
          project: ci.resolveWorkingDirectory(ci.currentWorkingDirectory),
          target: 'integration_test/a b.dart',
          secrets: const [Secret('PATH')],
          bundleRunnerCa: true,
          flutter: flutter.path,
          caPath: ca.path,
        ),
        throwsA(
          isA<StateError>().having((e) => e.message, 'message', contains('42')),
        ),
      );
      expect(await pubspec.readAsString(), original);
      expect(File('$app/integration_test/runner-ca.crt').existsSync(), isFalse);
      expect(
        File(await File('$app/defines-path').readAsString()).existsSync(),
        isFalse,
      );
    });
  });

  const visible = 'I flutter : E2E: dashboard visible';
  const pass = 'I flutter : 00:04 +1: All tests passed!';
  const fail = 'I flutter : 00:04 +0 -1: Some tests failed.';
  bool passed(List<String> lines, {int status = 0}) {
    final result = ApksimResult();
    lines.forEach(result.consume);
    return result.passed(status);
  }

  test('requires suite success and a clean exit', () {
    expect(passed([pass]), isTrue);
    expect(passed([]), isFalse);
    expect(passed([visible]), isFalse);
    expect(passed([pass], status: 124), isFalse);
  });

  test('failures and crashes take precedence over success', () {
    for (final error in [fail, 'Fatal signal 11', 'FATAL EXCEPTION']) {
      expect(passed([error, pass]), isFalse);
      expect(passed([pass, error]), isFalse);
    }
  });

  test('does not echo raw logs', () {
    final result = ApksimResult();
    expect(result.consume('Firebase: private data'), isNull);
    expect(
      result.consume('private data: All tests passed!'),
      'All tests passed!',
    );
  });
}
