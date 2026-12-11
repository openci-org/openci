import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:openci_workflow/openci_workflow.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory workspace;
  late OpenCI ci;
  late Uri envWorkflow;

  setUpAll(() async {
    final library = await Isolate.resolvePackageUri(
      Uri.parse('package:openci_workflow/openci_workflow.dart'),
    );
    envWorkflow = library!.resolve('../test/fixtures/run_patrol_with_env.dart');
    workspace = await Directory.systemTemp.createTemp('openci-patrol-test-');
    final cli = Directory('${workspace.path}/fixture_cli');
    await Directory('${cli.path}/bin').create(recursive: true);
    await File('${cli.path}/pubspec.yaml').writeAsString('''
name: patrol_cli
environment:
  sdk: ^3.11.5
''');
    await File('${cli.path}/bin/main.dart').writeAsString('''
import 'dart:convert';
import 'dart:io';
void main(List<String> args) {
  const option = '--dart-define-from-file=';
  final files = args.where((arg) => arg.startsWith(option));
  File('invocation.json').writeAsStringSync(jsonEncode({
    'args': args,
    'cwd': Directory.current.path,
    if (files.isNotEmpty)
      'defines': jsonDecode(
        File(files.single.substring(option.length)).readAsStringSync(),
      ),
  }));
  stdout.writeln('Patrol fixture stdout');
  stderr.writeln('Patrol fixture stderr');
  if (args.contains('--fixture-fail')) exitCode = 23;
}
''');
    for (final dir in ['', 'apps/mobile', 'apps/other app']) {
      final project = Directory('${workspace.path}/$dir');
      await project.create(recursive: true);
      await File('${project.path}/pubspec.yaml').writeAsString('''
name: patrol_workflow_fixture
environment:
  sdk: ^3.11.5
dependencies:
  patrol_cli:
    path: ${dir.isEmpty ? '' : '../../'}fixture_cli
''');
      final result = await Process.run(
        Platform.resolvedExecutable,
        ['pub', 'get', '--offline'],
        workingDirectory: project.path,
      );
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
    }
    ci = OpenCI(
      workflowName: 'Patrol test',
      ciTriggers: const [],
      workspacePath: workspace.path,
      currentWorkingDirectory: 'apps/mobile',
    );
  });
  tearDownAll(() => workspace.delete(recursive: true));

  Future<Map<String, dynamic>> invocation(String dir) async =>
      jsonDecode(
            await File('${workspace.path}/$dir/invocation.json').readAsString(),
          )
          as Map<String, dynamic>;

  Future<ProcessResult> runWithEnv(
    Map<String, String> env, {
    List<String> arguments = const [],
  }) async => Process.run(
    Platform.resolvedExecutable,
    [
      '--packages=${(await Isolate.packageConfig)!.toFilePath()}',
      envWorkflow.toFilePath(),
      ...arguments,
    ],
    workingDirectory: '${workspace.path}/apps/mobile',
    environment: {
      for (final entry in Platform.environment.entries)
        if (!entry.key.startsWith('PATROL_FIXTURE_')) entry.key: entry.value,
      ...env,
    },
    includeParentEnvironment: false,
  );

  for (final exitCode in [0, 1]) {
    test('runTest disposes the emulator after test exit $exitCode', () async {
      final events = <String>[];
      final patrol = PatrolCI(
        (_) => workspace.path,
        launchEmulator: () async {
          events.add('launch');
          return _TestEmulator(events);
        },
        processRunner: (executable, args, {required workingDirectory}) async {
          if (args.contains('test-without-building')) {
            expect(args.last, 'emulator-test');
            events.add('test');
            return exitCode;
          }
          events.add(args.contains('build') ? 'build' : args.single);
          return 0;
        },
      );
      final run = patrol.runTest();
      if (exitCode == 0) {
        await run;
      } else {
        await expectLater(run, throwsA(isA<ProcessException>()));
      }
      expect(events, ['build', '--stop', 'launch', 'test', 'dispose']);
    });
  }

  test(
    'uses the project CLI and inherits or overrides the workflow directory',
    () async {
      for (final (dir, expectedDir) in [
        (null, 'apps/mobile'),
        ('apps/other app', 'apps/other app'),
        ('', ''),
        (null, 'apps/mobile'),
      ]) {
        await ci.patrol.test(device: 'emulator-5554', dir: dir);
        final actual = await invocation(expectedDir);
        expect(actual['args'], ['test', '--device', 'emulator-5554']);
        expect(
          actual['cwd'],
          await Directory(
            '${workspace.path}/$expectedDir',
          ).resolveSymbolicLinks(),
        );
      }
    },
  );

  test('builds debug APKs with test discovery and Gradle reuse', () async {
    const build = ['build', 'android', '--debug', '--emit-test-manifest'];
    await ci.patrol.prepareApk(stopGradleDaemon: false);
    expect((await invocation('apps/mobile'))['args'], build);

    const targets = [
      'patrol_test/smoke_test.dart',
      "patrol_test/user's flow_test.dart",
    ];
    await ci.patrol.prepareApk(
      dir: 'apps/other app',
      targets: targets,
      stopGradleDaemon: false,
    );
    expect((await invocation('apps/other app'))['args'], [
      ...build,
      '--target',
      targets.first,
      '--target',
      targets.last,
    ]);
  });

  test('stops Gradle by default in the selected Android project', () async {
    final calls = <List<String>>[];
    final patrol = PatrolCI(
      ci.resolveWorkingDirectory,
      processRunner: (executable, args, {required workingDirectory}) async {
        calls.add([executable, workingDirectory, ...args]);
        return 0;
      },
    );
    const dir = 'apps/other app';
    await patrol.prepareApk(dir: dir);

    final project = ci.resolveWorkingDirectory(dir);
    final android = p.join(project, 'android');
    final wrapper = Platform.isWindows ? 'gradlew.bat' : 'gradlew';
    expect(calls, [
      [
        'dart',
        project,
        'run',
        'patrol_cli:main',
        'build',
        'android',
        '--debug',
        '--emit-test-manifest',
      ],
      [p.join(android, wrapper), android, '--stop'],
    ]);
  });

  test(
    'propagates the first failure when building and stopping Gradle',
    () async {
      for (final failedStep in ['build', '--stop']) {
        final steps = <String>[];
        final patrol = PatrolCI(
          (_) => workspace.path,
          processRunner: (executable, args, {required workingDirectory}) async {
            final step = executable == 'dart' ? 'build' : args.single;
            steps.add(step);
            return step == failedStep ? 23 : 0;
          },
        );
        await expectLater(
          patrol.prepareApk(stopGradleDaemon: true),
          throwsA(
            isA<ProcessException>().having((e) => e.errorCode, 'exit code', 23),
          ),
        );
        expect(steps, ['build', if (failedStep == '--stop') '--stop']);
      }
    },
  );

  test('runs prebuilt debug tests in the build project directory', () async {
    for (final (dir, expectedDir, device) in [
      (null, 'apps/mobile', 'emulator-5556'),
      ('apps/other app', 'apps/other app', 'device with spaces'),
    ]) {
      await ci.patrol.testWithoutBuilding(device: device, dir: dir);
      expect((await invocation(expectedDir))['args'], [
        'test-without-building',
        '--debug',
        '--device',
        device,
      ]);
    }
  });

  test(
    'creates a separate output directory only when recording',
    () async {
      final videos = Directory(
        p.join(workspace.path, 'apps/mobile/build/patrol-videos'),
      );
      final outputs = <String>{};
      for (final capture in [false, true, true]) {
        await ci.patrol.testWithoutBuilding(
          device: 'device',
          captureVideo: capture,
        );
        expect(await videos.exists(), capture);
        final args = (await invocation('apps/mobile'))['args'] as List;
        expect(args.contains('--record-video'), capture);
        expect(args.contains('--video-output-dir'), capture);
        if (capture) {
          final output = p.normalize(
            p.join(workspace.path, 'apps/mobile', args.last as String),
          );
          expect(p.dirname(output), videos.path);
          expect(await Directory(output).exists(), isTrue);
          outputs.add(output);
        }
      }
      expect(outputs, hasLength(2));
      expect(await videos.list().length, 2);
    },
  );

  test('exposes uploaded previews on success and on Patrol failure', () async {
    const urls = ['https://example.com/one', 'https://example.com/two'];
    for (final exitCode in [0, 23]) {
      final patrol = PatrolCI(
        (_) => workspace.path,
        processRunner: (_, _, {required workingDirectory}) async => exitCode,
        uploadRecordings: (_) async => urls,
      );
      final run = patrol.testWithoutBuilding(
        device: 'device',
        captureVideo: true,
      );
      if (exitCode == 0) {
        final result = await run;
        expect(result.previewUrl, urls.first);
        expect(result.previewUrls, urls);
      } else {
        await expectLater(
          run,
          throwsA(
            isA<PatrolTestFailure>()
                .having((e) => e.errorCode, 'exit code', exitCode)
                .having((e) => e.result.previewUrls, 'previews', urls),
          ),
        );
      }
    }
  });

  test(
    'propagates a prebuilt test failure without attempting a build',
    () async {
      late File recording;
      late Directory attemptedUpload;
      final calls = <List<String>>[];
      final patrol = PatrolCI(
        (_) => workspace.path,
        uploadRecordings: (directory) async {
          attemptedUpload = directory;
          throw StateError('Upload failed');
        },
        processRunner: (_, args, {required workingDirectory}) async {
          calls.add(args);
          final output = args[args.indexOf('--video-output-dir') + 1];
          recording = File(p.join(workingDirectory, output, 'test.mp4'));
          await recording.writeAsBytes([42]);
          return 23;
        },
      );
      await expectLater(
        patrol.testWithoutBuilding(device: 'emulator-5556', captureVideo: true),
        throwsA(
          isA<ProcessException>().having((e) => e.errorCode, 'exit code', 23),
        ),
      );
      expect(attemptedUpload.path, recording.parent.path);
      expect(await recording.readAsBytes(), [42]);
      expect(calls.single, contains('test-without-building'));
    },
  );

  test('forwards targets and extra options without shell expansion', () async {
    const literal =
        r'''space ' "$OPENCI_PATROL_TEST" `printf expanded` $(printf expanded); echo injected''';
    await ci.patrol.test(
      device: 'iPhone 17 Pro',
      targets: ['patrol_test/first_test.dart', 'patrol_test/$literal.dart'],
      verbose: true,
      additionalArguments: ['--flavor', literal, '--tags', 'smoke && !slow'],
    );
    expect((await invocation('apps/mobile'))['args'], [
      '--verbose',
      'test',
      '--device',
      'iPhone 17 Pro',
      '--target',
      'patrol_test/first_test.dart',
      '--target',
      'patrol_test/$literal.dart',
      '--flavor',
      literal,
      '--tags',
      'smoke && !slow',
    ]);
  });

  test('nonzero child exit throws while allowing finally cleanup', () async {
    var cleanedUp = false;
    Future<void> run() async {
      try {
        await ci.patrol.test(
          device: 'emulator-5554',
          additionalArguments: [
            '--fixture-fail',
            '--dart-define=TOKEN=private-value',
          ],
        );
      } finally {
        cleanedUp = true;
      }
    }

    await expectLater(
      run(),
      throwsA(
        isA<ProcessException>()
            .having((error) => error.errorCode, 'exit code', 23)
            .having(
              (error) => error.toString(),
              'diagnostic',
              isNot(contains('private-value')),
            ),
      ),
    );
    expect(cleanedUp, isTrue);
    // The parent process stays alive and can run another test.
    await ci.patrol.test(device: 'emulator-5554');
  });

  test('prepareApk passes build secrets through a temporary file', () async {
    const values = {'PATROL_FIXTURE_PASSWORD': 'a quoted "value" = 1'};
    final result = await runWithEnv(values, arguments: ['--prepare-apk']);
    expect(result.exitCode, 0, reason: result.stderr.toString());
    final call = await invocation('apps/mobile');
    expect(call['defines'], values);
    const option = '--dart-define-from-file=';
    final args = (call['args'] as List).cast<String>();
    expect(args, [
      'build',
      'android',
      '--debug',
      '--emit-test-manifest',
      startsWith(option),
    ]);
    expect(await File(args.last.substring(option.length)).exists(), isFalse);
  });

  test('passes env by file and removes it on success and failure', () async {
    const values = {
      'PATROL_FIXTURE_EMAIL': 'tester@example.test',
      'PATROL_FIXTURE_PASSWORD': 'a "quoted" value, with=equals\n次の行',
    };
    const option = '--dart-define-from-file=';
    for (final extra in [
      <String>[],
      ['--fixture-fail'],
    ]) {
      final result = await runWithEnv(values, arguments: extra);
      expect(
        result.exitCode,
        extra.isEmpty ? 0 : isNot(0),
        reason: result.stderr.toString(),
      );
      final call = await invocation('apps/mobile');
      expect(call['defines'], values);
      final args = (call['args'] as List).cast<String>();
      expect(args, [
        'test',
        '--device',
        'device',
        startsWith(option),
        ...extra,
      ]);
      for (final value in values.values) {
        expect(args.join(' '), isNot(contains(value)));
        expect('${result.stdout}${result.stderr}', isNot(contains(value)));
      }
      final file = File(args[3].substring(option.length));
      expect(await file.parent.exists(), isFalse);
    }
  });

  test('rejects missing and empty env secrets before running Patrol', () async {
    for (final password in [null, '']) {
      final result = await runWithEnv({
        'PATROL_FIXTURE_EMAIL': 'tester@example.test',
        'PATROL_FIXTURE_PASSWORD': ?password,
      });
      expect(result.exitCode, isNot(0));
      expect(result.stderr, contains("Secret 'PATROL_FIXTURE_PASSWORD'"));
      expect(result.stdout, isNot(contains('Patrol fixture stdout')));
    }
  });

  test(
    'process startup failures also throw without echoing extra options',
    () async {
      await expectLater(
        ci.patrol.test(
          dir: 'does-not-exist',
          device: 'emulator-5554',
          additionalArguments: ['--dart-define=TOKEN=private-value'],
        ),
        throwsA(
          isA<ProcessException>().having(
            (error) => error.toString(),
            'diagnostic',
            isNot(contains('private-value')),
          ),
        ),
      );
    },
  );

  test('waits for the CLI before completing', () async {
    final completed = Completer<int>();
    final patrol = PatrolCI(
      (_) => workspace.path,
      processRunner: (_, _, {required workingDirectory}) => completed.future,
    );
    var finished = false;
    final future = patrol.test(device: 'device').then((_) => finished = true);
    await Future<void>.value();
    expect(finished, isFalse);
    completed.complete(0);
    await future;
    expect(finished, isTrue);
  });

  test('rejects empty device or target without starting a process', () async {
    final patrol = PatrolCI(
      (_) => workspace.path,
      processRunner: (_, _, {required workingDirectory}) async {
        fail('Invalid options must not start Patrol.');
      },
    );
    for (final run in [
      () => patrol.prepareApk(targets: [' ']),
      () => patrol.testWithoutBuilding(device: ' '),
      () => patrol.test(device: ''),
      () => patrol.test(device: ' '),
      () => patrol.test(device: 'device', targets: [' ']),
      () => patrol.test(device: 'device', targets: ['test.dart', '']),
    ]) {
      await expectLater(run(), throwsArgumentError);
    }
  });
}

class _TestEmulator implements AndroidEmulator {
  _TestEmulator(this.events);
  final List<String> events;

  @override
  String get id => 'emulator-test';

  @override
  AndroidEmulatorBle get ble => throw UnimplementedError();

  @override
  Future<void> dispose() async => events.add('dispose');
}
