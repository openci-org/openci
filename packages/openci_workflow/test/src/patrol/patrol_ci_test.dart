import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:openci_workflow/openci_workflow.dart';
import 'package:openci_workflow/src/patrol/recording_comment.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  test('recording comment requires a URL and links every recording', () {
    expect(() => recordingComment([]), throwsStateError);
    expect(() => recordingComment(['']), throwsStateError);
    const one = 'https://example.com/one';
    const two = 'https://example.com/two';
    expect(recordingComment([one]), '[Watch recording]($one)');
    expect(
      recordingComment([one, two]),
      '1. [Watch recording]($one)\n2. [Watch recording]($two)',
    );
  });

  late Directory workspace;
  late OpenCI ci;

  setUpAll(() async {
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
  File('invocation.json').writeAsStringSync(jsonEncode({
    'args': args,
    'cwd': Directory.current.path,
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

  PatrolCI patrolWithEmulator(
    List<String> events, {
    int testExitCode = 0,
    Future<void> Function(PatrolTestResult)? postRecording,
  }) {
    return PatrolCI(
      (_) => workspace.path,
      launchEmulator: () async {
        events.add('launch');
        return _TestEmulator(events);
      },
      postRecording: postRecording,
      uploadRecordings: (_) async {
        events.add('upload');
        return ['https://example.com/video'];
      },
      processRunner: (executable, args, {required workingDirectory}) async {
        if (args.contains('--verbose')) {
          expect(args.take(4), [
            'run',
            'patrol_cli:main',
            '--verbose',
            'test-without-building',
          ]);
          events.add('verbose');
        }
        if (args.contains('test-without-building')) {
          expect(args[args.indexOf('--device') + 1], 'emulator-test');
          if (args.contains('--record-video')) events.add('record');
          events.add('test');
          return testExitCode;
        }
        events.add(args.contains('build') ? 'build' : args.single);
        return 0;
      },
    );
  }

  test(
    'runTest stops Gradle before boot and disposes the emulator after success',
    () async {
      final events = <String>[];
      await patrolWithEmulator(events).runTest();
      expect(events, ['build', '--stop', 'launch', 'test', 'dispose']);
    },
  );

  for (final capture in [false, true]) {
    test(
      'runTest enables verbose test logs with captureVideo=$capture',
      () async {
        final events = <String>[];
        await patrolWithEmulator(
          events,
        ).runTest(verbose: true, captureVideo: capture);
        expect(
          events,
          containsAllInOrder(['build', 'launch', 'verbose', 'test']),
        );
      },
    );
  }

  test('runTest disposes the emulator and propagates a test failure', () async {
    final events = <String>[];
    final patrol = patrolWithEmulator(events, testExitCode: 1);
    await expectLater(patrol.runTest(), throwsA(isA<ProcessException>()));
    expect(events, ['build', '--stop', 'launch', 'test', 'dispose']);
  });

  test('captureVideo alone does not comment', () async {
    final events = <String>[];
    final patrol = patrolWithEmulator(
      events,
      postRecording: (_) async => events.add('comment'),
    );
    await patrol.runTest(captureVideo: true);
    expect(events, contains('upload'));
    expect(events, isNot(contains('comment')));
  });

  for (final exitCode in [0, 23]) {
    for (final failComment in [false, true]) {
      test(
        'commentRecording with exit $exitCode and failComment=$failComment',
        () async {
          final events = <String>[];
          final patrol = patrolWithEmulator(
            events,
            testExitCode: exitCode,
            postRecording: (result) async {
              events.add('comment ${result.previewUrls.single}');
              if (failComment) throw StateError('comment failed');
            },
          );
          final run = patrol.runTest(commentRecording: true);
          if (exitCode != 0) {
            await expectLater(
              run,
              throwsA(
                isA<PatrolTestFailure>().having(
                  (e) => e.errorCode,
                  'exit code',
                  exitCode,
                ),
              ),
            );
          } else if (failComment) {
            await expectLater(run, throwsStateError);
          } else {
            expect((await run).previewUrls, ['https://example.com/video']);
          }
          expect(
            events,
            containsAllInOrder([
              'record',
              'test',
              'upload',
              'comment https://example.com/video',
            ]),
          );
          expect(events.where((e) => e.startsWith('comment')), hasLength(1));
          expect(events, contains('dispose'));
        },
      );
    }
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
        await ci.patrol.testWithoutBuilding(device: 'emulator-5554', dir: dir);
        final actual = await invocation(expectedDir);
        expect(actual['args'], [
          'test-without-building',
          '--debug',
          '--device',
          'emulator-5554',
        ]);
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
      launchEmulator: ci.launchAndroidEmulator,
      processRunner: (executable, args, {required workingDirectory}) async {
        calls.add([executable, workingDirectory, ...args]);
        return 0;
      },
    );
    const dir = 'apps/other app';
    await patrol.prepareApk(dir: dir);

    final project = ci.resolveWorkingDirectory(dir);
    final android = p.join(project, 'android');
    const wrapper = 'gradlew';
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
          launchEmulator: ci.launchAndroidEmulator,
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
    'requests 540x960 video in a separate directory only when recording',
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
        expect(args.contains('--video-size'), capture);
        expect(args.contains('--video-output-dir'), capture);
        if (capture) {
          expect(args[args.indexOf('--video-size') + 1], '540x960');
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
        launchEmulator: ci.launchAndroidEmulator,
        processRunner: (_, _, {required workingDirectory}) async => exitCode,
        uploadRecordings: (_) async => urls,
      );
      final run = patrol.testWithoutBuilding(
        device: 'device',
        captureVideo: true,
      );
      if (exitCode == 0) {
        final result = await run;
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
        launchEmulator: ci.launchAndroidEmulator,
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

  test('waits for the CLI before completing', () async {
    final completed = Completer<int>();
    final patrol = PatrolCI(
      (_) => workspace.path,
      launchEmulator: ci.launchAndroidEmulator,
      processRunner: (_, _, {required workingDirectory}) => completed.future,
    );
    var finished = false;
    final future = patrol
        .testWithoutBuilding(device: 'device')
        .then((_) => finished = true);
    await Future<void>.value();
    expect(finished, isFalse);
    completed.complete(0);
    await future;
    expect(finished, isTrue);
  });

  test('rejects empty device or target without starting a process', () async {
    final patrol = PatrolCI(
      (_) => workspace.path,
      launchEmulator: ci.launchAndroidEmulator,
      processRunner: (_, _, {required workingDirectory}) async {
        fail('Invalid options must not start Patrol.');
      },
    );
    for (final run in [
      () => patrol.prepareApk(targets: [' ']),
      () => patrol.testWithoutBuilding(device: ' '),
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
