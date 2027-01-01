import 'dart:async';
import 'dart:io';

import 'package:openci_workflow/openci_workflow.dart';
import 'package:test/test.dart';

void main() {
  const workspace = '/tmp/openci-workspace';
  final commands = <String, Future<void> Function(FlutterCI, {String? dir})>{
    'flutter pub get': (flutter, {dir}) => flutter.pubGet(dir: dir),
    'flutter pub get --enforce-lockfile': (flutter, {dir}) =>
        flutter.pubGet(dir: dir, enforceLockfile: true),
    'flutter analyze --suppress-analytics --no-pub': (flutter, {dir}) =>
        flutter.staticAnalysis(dir: dir, noPub: true),
    'flutter analyze --suppress-analytics': (flutter, {dir}) =>
        flutter.staticAnalysis(dir: dir),
    'flutter analyze': (flutter, {dir}) =>
        flutter.staticAnalysis(dir: dir, suppressAnalytics: false),
    'flutter analyze --suppress-analytics --no-fatal-infos': (flutter, {dir}) =>
        flutter.staticAnalysis(dir: dir, noFatalInfos: true),
    'flutter analyze --suppress-analytics --no-fatal-warnings':
        (flutter, {dir}) =>
            flutter.staticAnalysis(dir: dir, noFatalWarnings: true),
    'flutter analyze --suppress-analytics --no-fatal-infos --no-fatal-warnings':
        (flutter, {dir}) => flutter.staticAnalysis(
          dir: dir,
          noFatalInfos: true,
          noFatalWarnings: true,
        ),
    'flutter test': (flutter, {dir}) => flutter.unitTests(dir: dir),
    'flutter test --no-pub': (flutter, {dir}) =>
        flutter.unitTests(dir: dir, noPub: true),
    "flutter test --no-pub --tags 'smoke'": (flutter, {dir}) =>
        flutter.unitTests(dir: dir, noPub: true, tags: 'smoke'),
    "flutter test --no-pub --tags 'golden'": (flutter, {dir}) =>
        flutter.goldenTest(dir: dir),
    "TZ='Asia/Tokyo' flutter test --exclude-tags 'golden'": (flutter, {dir}) =>
        flutter.unitTests(
          dir: dir,
          tz: TimeZone.asiaTokyo,
          excludeTags: 'golden',
        ),
    'flutter build web --release': (flutter, {dir}) =>
        flutter.buildWeb(dir: dir, wasm: false),
    'flutter build web --release --wasm': (flutter, {dir}) =>
        flutter.buildWeb(dir: dir),
    'flutter build web --release --wasm --no-pub': (flutter, {dir}) =>
        flutter.buildWeb(dir: dir, noPub: true),
    'flutter build web --release --wasm --web-content-hash --no-pub':
        (flutter, {dir}) =>
            flutter.buildWeb(dir: dir, webContentHash: true, noPub: true),
    "flutter build web --release --wasm --no-pub --dart-define 'PUBLIC_NAME=Test App'":
        (flutter, {dir}) => flutter.buildWeb(
          dir: dir,
          noPub: true,
          dartDefines: const {'PUBLIC_NAME': 'Test App'},
        ),
    'flutter build apk': (flutter, {dir}) => flutter.buildApk(dir: dir),
    "flutter build apk --target-platform android-arm64 --flavor 'staging' --build-number '1002'":
        (flutter, {dir}) => flutter.buildApk(
          dir: dir,
          flavor: 'staging',
          buildNumber: '1002',
          arm64Only: true,
        ),
    "flutter build apk --flavor 'staging'": (flutter, {dir}) =>
        flutter.buildApk(dir: dir, flavor: 'staging'),
    "flutter build apk --flavor 'staging' --dart-define 'API_URL=https://example.test' --dart-define 'FEATURE_ENABLED=true'":
        (flutter, {dir}) => flutter.buildApk(
          dir: dir,
          flavor: 'staging',
          dartDefines: {
            'API_URL': 'https://example.test',
            'FEATURE_ENABLED': 'true',
          },
        ),
    'flutter build appbundle': (flutter, {dir}) => flutter.buildAab(dir: dir),
    "flutter build appbundle --flavor 'production'": (flutter, {dir}) =>
        flutter.buildAab(dir: dir, flavor: 'production'),
    "flutter build appbundle --dart-define 'API_URL=https://example.test' --dart-define 'FEATURE_ENABLED=true'":
        (flutter, {dir}) => flutter.buildAab(
          dir: dir,
          dartDefines: {
            'API_URL': 'https://example.test',
            'FEATURE_ENABLED': 'true',
          },
        ),
  };

  for (final (command, execute) in commands.entries.map(
    (entry) => (entry.key, entry.value),
  )) {
    group(command, () {
      for (final directory in <String?>[
        null,
        '',
        const WorkspaceDirectory('apps/dashboard'),
      ]) {
        test('inherits the workflow directory: $directory', () async {
          final calls = <(String, String)>[];
          final ci = OpenCI(
            workflowName: 'test',
            ciTriggers: const [CITrigger.push(branch: 'test')],
            workspacePath: workspace,
            currentWorkingDirectory: directory,
            commandRunner: (command, {required workingDirectory}) async {
              calls.add((command, workingDirectory));
            },
          );

          await execute(ci.flutter);

          final expectedDirectory = directory == null || directory.isEmpty
              ? workspace
              : '$workspace${Platform.pathSeparator}apps/dashboard';
          expect(calls, [(command, expectedDirectory)]);
        });
      }

      for (final (dir, relativePath) in [
        ('', ''),
        (const WorkspaceDirectory('.'), '.'),
        (const WorkspaceDirectory('apps/other app'), 'apps/other app'),
      ]) {
        test('overrides the directory for only this call: $dir', () async {
          final calls = <(String, String)>[];
          final ci = OpenCI(
            workflowName: 'test',
            ciTriggers: const [CITrigger.push(branch: 'test')],
            workspacePath: workspace,
            currentWorkingDirectory: 'apps/dashboard',
            commandRunner: (command, {required workingDirectory}) async {
              calls.add((command, workingDirectory));
            },
          );

          await execute(ci.flutter, dir: dir);
          await execute(ci.flutter);

          final expectedDirectory = relativePath.isEmpty
              ? workspace
              : '$workspace${Platform.pathSeparator}$relativePath';
          expect(calls, [
            (command, expectedDirectory),
            (command, '$workspace${Platform.pathSeparator}apps/dashboard'),
          ]);
        });
      }

      test('waits for the command to complete', () async {
        final completion = Completer<void>();
        final ci = OpenCI(
          workflowName: 'test',
          ciTriggers: const [CITrigger.push(branch: 'test')],
          workspacePath: workspace,
          commandRunner: (_, {required workingDirectory}) => completion.future,
        );
        var finished = false;
        final result = execute(ci.flutter).then((_) => finished = true);

        await Future<void>.value();
        expect(finished, isFalse);
        completion.complete();
        await result;
        expect(finished, isTrue);
      });

      test('propagates command failures', () async {
        final error = StateError('Could not start Flutter');
        final ci = OpenCI(
          workflowName: 'test',
          ciTriggers: const [CITrigger.push(branch: 'test')],
          workspacePath: workspace,
          commandRunner: (_, {required workingDirectory}) =>
              Future.error(error),
        );

        await expectLater(execute(ci.flutter), throwsA(same(error)));
      });
    });
  }

  group('unit test arguments', () {
    const literal =
        r'''tag' "$OPENCI_TEST_VALUE" `printf expanded` $(printf expanded); printf injected''';
    for (final (tz, expectedTimeZone) in <(TimeZone?, String)>[
      (null, 'Europe/London'),
      (TimeZone.utc, 'UTC'),
      (TimeZone.asiaTokyo, 'Asia/Tokyo'),
    ]) {
      for (final (tags, excludeTags) in <(String?, String?)>[
        (null, null),
        ('golden', null),
        (null, 'golden'),
        ('smoke && fast', 'golden || slow'),
        ('', ''),
        (literal, literal),
      ]) {
        test(
          'passes the time zone and literal selectors: $tz, $tags, $excludeTags',
          () async {
            final flutter = FlutterCI((command, {workingDirectory}) async {
              final result = await Process.run(
                'sh',
                [
                  '-c',
                  r'''flutter() { sh -c 'printf "%s\000" "$TZ" "$@"' flutter "$@"; }'''
                      '\n$command',
                ],
                environment: {
                  'TZ': 'Europe/London',
                  'OPENCI_TEST_VALUE': 'expanded',
                },
              );

              expect(result.exitCode, 0, reason: result.stderr.toString());
              expect((result.stdout as String).split('\u0000'), [
                expectedTimeZone,
                'test',
                if (tags != null) ...['--tags', tags],
                if (excludeTags != null) ...['--exclude-tags', excludeTags],
                '',
              ]);
            });

            await flutter.unitTests(
              tz: tz,
              tags: tags,
              excludeTags: excludeTags,
            );
          },
        );
      }
    }
  });

  test('isLightning falls back to Flutter without a workflow', () async {
    final calls = <String>[];
    final flutter = FlutterCI((command, {workingDirectory}) async {
      calls.add(command);
    });

    await flutter.buildApk(isLightning: true, buildNumber: '1002');

    expect(calls, ["flutter build apk --build-number '1002'"]);
  });

  for (final (target, build)
      in <(String, Future<void> Function(FlutterCI, String?))>[
        ('apk', (flutter, flavor) => flutter.buildApk(flavor: flavor)),
        ('appbundle', (flutter, flavor) => flutter.buildAab(flavor: flavor)),
      ]) {
    group('$target flavor arguments', () {
      for (final flavor in <String?>[
        null,
        'production',
        '',
        r'''staging' "$OPENCI_TEST_FLAVOR" `printf expanded` $(printf expanded); printf injected''',
      ]) {
        test('passes the literal flavor to the command: $flavor', () async {
          final flutter = FlutterCI((command, {workingDirectory}) async {
            final result = await Process.run(
              'sh',
              [
                '-c',
                r'''flutter() { printf '%s\000' "$@"; }'''
                    '\n$command',
              ],
              environment: {'OPENCI_TEST_FLAVOR': 'expanded'},
            );

            expect(result.exitCode, 0, reason: result.stderr.toString());
            expect((result.stdout as String).split('\u0000'), [
              'build',
              target,
              if (flavor != null) ...['--flavor', flavor],
              '',
            ]);
          });

          await build(flutter, flavor);
        });
      }
    });
  }

  for (final (target, build)
      in <(String, Future<void> Function(FlutterCI, Map<String, String>))>[
        (
          'apk',
          (flutter, defines) =>
              flutter.buildApk(flavor: 'staging', dartDefines: defines),
        ),
        (
          'appbundle',
          (flutter, defines) =>
              flutter.buildAab(flavor: 'staging', dartDefines: defines),
        ),
      ]) {
    group('$target Dart defines', () {
      for (final (name, defines) in <(String, Map<String, String>)>[
        ('empty', {}),
        (
          'multiple',
          {'API_URL': 'https://example.test', 'FEATURE_ENABLED': 'true'},
        ),
        (
          'special characters',
          {
            'EMPTY': '',
            'SPACE': 'hello world',
            'EQUALS': 'one=two=three',
            'COMMAS': 'one,two,three',
            'UNICODE': '日本語',
            'NEWLINE': 'first\nsecond',
            'SHELL':
                r'''value' "$OPENCI_TEST_DEFINE" `printf expanded` $(printf expanded); printf injected''',
            r'''key' "$OPENCI_TEST_DEFINE" `printf expanded` $(printf expanded); printf injected''':
                'literal key',
          },
        ),
      ]) {
        test('passes each definition as a literal argument: $name', () async {
          final flutter = FlutterCI((command, {workingDirectory}) async {
            final result = await Process.run(
              'sh',
              [
                '-c',
                r'''flutter() { printf '%s\000' "$@"; }'''
                    '\n$command',
              ],
              environment: {'OPENCI_TEST_DEFINE': 'expanded'},
            );

            expect(result.exitCode, 0, reason: result.stderr.toString());
            expect((result.stdout as String).split('\u0000'), [
              'build',
              target,
              '--flavor',
              'staging',
              for (final entry in defines.entries) ...[
                '--dart-define',
                '${entry.key}=${entry.value}',
              ],
              '',
            ]);
          });

          await build(flutter, defines);
        });
      }
    });
  }

  test('each workflow keeps its own working directory', () async {
    final directories = <String>[];
    Future<void> record(
      String command, {
      required String workingDirectory,
    }) async {
      directories.add(workingDirectory);
    }

    final dashboard = OpenCI(
      workflowName: 'test',
      ciTriggers: const [CITrigger.push(branch: 'test')],
      workspacePath: workspace,
      currentWorkingDirectory: 'apps/dashboard',
      commandRunner: record,
    );
    final mobile = OpenCI(
      workflowName: 'test',
      ciTriggers: const [CITrigger.push(branch: 'test')],
      workspacePath: workspace,
      currentWorkingDirectory: 'apps/mobile',
      commandRunner: record,
    );

    await dashboard.flutter.staticAnalysis();
    await mobile.flutter.unitTests();
    await dashboard.flutter.unitTests();

    expect(directories, [
      '$workspace${Platform.pathSeparator}apps/dashboard',
      '$workspace${Platform.pathSeparator}apps/mobile',
      '$workspace${Platform.pathSeparator}apps/dashboard',
    ]);
  });
}
