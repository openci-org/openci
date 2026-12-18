import 'dart:convert';
import 'dart:io';

import 'package:openci_workflow/openci_workflow.dart';
import 'package:openci_workflow/src/apksim.dart';
import 'package:openci_workflow/src/apksim_benchmark.dart';
import 'package:test/test.dart';

void main() {
  const assembly =
      "Starting process 'command flutter'. Command: /sdk/bin/flutter "
      '--verbose assemble --output /build/debug '
      '-dTargetFile=integration_test/suite/main.dart '
      '-dTargetPlatform=android -dBuildMode=debug -dTrackWidgetCreation=true '
      '--DartDefines=ZGVtbz0x -dFlavor= -dAndroidArchs=android-x64 '
      '-dMinSdkVersion=24 debug_android_application';
  test('replays only Flutter assembly flags for the APK experiment', () {
    expect(assemblyFlags(assembly), [
      '-dTargetFile=integration_test/suite/main.dart',
      '-dTargetPlatform=android',
      '-dBuildMode=debug',
      '-dTrackWidgetCreation=true',
      '--DartDefines=ZGVtbz0x',
      '-dFlavor=',
      '-dAndroidArchs=android-x64',
      '-dMinSdkVersion=24',
    ]);
  });

  test('rejects unsupported builds without exposing the invocation', () {
    expect(
      () => assemblyFlags(assembly.replaceFirst('android-x64', 'android-arm')),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          isNot(contains('ZGVtbz0x')),
        ),
      ),
    );
  });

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

    test('limits benchmarking to generated, unflavored suites', () async {
      await expectLater(
        ci.runIntegrationTest(target: 'test.dart', benchmarkApk: true),
        throwsArgumentError,
      );
      await expectLater(
        ci.runIntegrationTest(
          targets: [('a.dart', []), ('b.dart', [])],
          flavor: 'prod',
          benchmarkApk: true,
        ),
        throwsArgumentError,
      );
    });

    test(
      'rejects ambiguous or empty entrypoints before launching CI',
      () async {
        await expectLater(ci.runIntegrationTest(), throwsArgumentError);
        await expectLater(
          ci.runIntegrationTest(targets: []),
          throwsArgumentError,
        );
        await expectLater(
          ci.runIntegrationTest(target: 'a.dart', targets: [('b.dart', [])]),
          throwsArgumentError,
        );
        await expectLater(
          ci.runIntegrationTest(targets: [('a.dart', []), (' ', [])]),
          throwsArgumentError,
        );
        await expectLater(
          ci.runIntegrationTest(
            targets: [('a.dart', [])],
            secrets: const [Secret('PATH')],
          ),
          throwsArgumentError,
        );
      },
    );

    test('builds one ordered suite and combines secrets by key', () async {
      final app = '${root.path}/app';
      final flutter = await File('$app/flutter').writeAsString(r'''#!/bin/sh
set -eu
test ! -e suite
cp "$7" suite
test "$8" = "--flavor"
test "$9" = "prod"
defines="${10#--dart-define-from-file=}"
cp "$defines" defines
printf '%s' "$defines" > defines-path
''');
      await Process.run('chmod', ['700', flutter.path]);
      final apk = await buildApk(
        ci,
        project: app,
        targets: const [
          ('integration_test/admin.dart', [Secret('PATH')]),
          ('integration_test/nested/a b.dart', []),
          (r'integration_test/$player.dart', [Secret('HOME'), Secret('PATH')]),
        ],
        flavor: 'prod',
        bundleRunnerCa: false,
        flutter: flutter.path,
      );
      expect(apk, '$app/build/app/outputs/flutter-apk/app-prod-debug.apk');
      final suite = await File('$app/suite').readAsString();
      expect(suite, contains('"../admin.dart" as suite0'));
      expect(suite, contains('"../nested/a%20b.dart" as suite1'));
      expect(suite, contains(r'integration_test/\$player.dart'));
      expect(
        suite,
        stringContainsInOrder([
          'ensureInitialized();',
          'suite0.main',
          'suite1.main',
          'suite2.main',
        ]),
      );
      final defines =
          jsonDecode(await File('$app/defines').readAsString()) as Map;
      expect(defines.keys, unorderedEquals(['PATH', 'HOME']));
      expect(
        File(await File('$app/defines-path').readAsString()).existsSync(),
        isFalse,
      );
      expect(Directory('$app/integration_test').listSync(), isEmpty);
    });

    test('removes a failed suite without deleting user files', () async {
      final app = '${root.path}/app';
      final original = await File(
        '$app/integration_test/main.dart',
      ).writeAsString('original');
      await expectLater(
        buildApk(
          ci,
          project: app,
          targets: const [
            ('integration_test/main.dart', []),
            ('integration_test/b.dart', []),
          ],
          bundleRunnerCa: false,
          flutter: '/usr/bin/false',
        ),
        throwsStateError,
      );
      expect(await original.readAsString(), 'original');
      expect(original.parent.listSync(), hasLength(1));
    });

    test('opting out of runner CA bundling needs no assets', () async {
      final apk = await buildApk(
        ci,
        project: ci.resolveWorkingDirectory(ci.currentWorkingDirectory),
        targets: const [('test.dart', [])],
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
          targets: const [('test.dart', [])],
          flavor: 'demoProd',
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
          targets: const [
            ('integration_test/a b.dart', [Secret('PATH')]),
          ],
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

  group('apksim failure diagnostics', () {
    const admin = 'integration_test/admin_test.dart';
    const player = 'integration_test/player_diary_test.dart';
    const header =
        'I flutter : ══╡ EXCEPTION CAUGHT BY FLUTTER TEST FRAMEWORK ╞══';
    test('reports the test frame without printing private exception data', () {
      final result = ApksimResult(targets: [admin, player]);
      final events = [
        'I flutter : 00:02 +1: $player private test name',
        header,
        'I flutter : The following StateError was thrown running a test:',
        'I flutter : Bad state: No element',
        'I flutter : #0 Iterable.single (dart:core/iterable.dart:694:25)',
        'I flutter : #1 waitFor (file:///private/integration_test/helpers/login.dart:67:28)',
        'I flutter : #2 main.<anonymous closure> (file:///private/$player:66:5)',
        'I flutter : #3 private (file:///private/$player:15:1)',
        'I flutter : 00:08 +1 -1: $admin private test name',
        fail,
      ].map(result.consume).nonNulls.toList();
      expect(events, [
        'Running $player',
        'Flutter test exception in $player',
        'StateError',
        'Bad state: No element',
        '  at $player:66:5',
        'Running $admin',
        'Some tests failed.',
      ]);
      expect(result.failure, '$player:66:5: Bad state: No element');
      expect(result.passed(0), isFalse);
    });

    test('never copies test descriptions, messages or arbitrary paths', () {
      final result = ApksimResult(targets: [player]);
      expect(result.consume(header), 'Flutter test exception in $player');
      for (final line in [
        'The following PrivateTokenError was thrown running a test:',
        'Bad state: private@example.com',
        'Expected: private password',
        'Actual: Text("private diary")',
        '#1 callback (file:///private/secret.dart:11:2)',
        'The test description was: private',
        'Firebase token: private',
      ]) {
        expect(result.consume(line), isNull);
      }
      expect(result.failure, player);
      expect(
        result.consume('Timed out waiting for private'),
        'Widget wait timed out',
      );
      expect(result.failure, '$player: Widget wait timed out');
    });

    test('does not attribute later exceptions to an earlier stack frame', () {
      final result = ApksimResult(targets: [admin, player]);
      result.consume(header);
      result.consume('#0 main (file:///app/$admin:41:9)');
      expect(result.failure, '$admin:41:9');
      result.consume('I flutter : 00:03 +0 -1: $player another test');
      result.consume(header);
      result.consume('The following TestFailure was thrown running a test:');
      expect(result.failure, '$player: TestFailure');
    });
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
