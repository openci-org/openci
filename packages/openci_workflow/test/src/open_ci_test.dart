import 'dart:convert';
import 'dart:io';

import 'package:openci_workflow/openci_workflow.dart';
import 'package:test/test.dart';

void main() {
  test(
    'OpenCI.init defaults to macOS and accepts both Linux presets',
    () async {
      final mac = await OpenCI.init(workflowName: 'Default', ciTriggers: []);
      final medium = await OpenCI.init(
        workflowName: 'Build',
        ciTriggers: [],
        machine: .linuxMedium,
      );
      final large = await OpenCI.init(
        workflowName: 'Build',
        ciTriggers: [],
        machine: .linuxLarge,
      );

      expect(mac.machine, MachineType.macOsLatest);
      expect(medium.machine.runsOn, 'linux-medium');
      expect(large.machine.runsOn, 'linux-large');
      expect(MachineType.values, [mac.machine, medium.machine, large.machine]);
    },
  );

  group('OpenCI.resolveWorkingDirectory', () {
    const workspacePath = '/tmp/openci_workspace';
    final openCI = OpenCI(
      workflowName: 'test',
      ciTriggers: const [CITrigger.push(branch: 'test')],
      workspacePath: workspacePath,
    );

    test('returns workspace path when relative cwd is omitted', () {
      expect(openCI.resolveWorkingDirectory(), workspacePath);
    });

    test('returns workspace path when relative cwd is empty', () {
      expect(openCI.resolveWorkingDirectory(''), workspacePath);
    });

    test('joins relative cwd onto the workspace path', () {
      expect(
        openCI.resolveWorkingDirectory('apps/dashboard'),
        '$workspacePath${Platform.pathSeparator}apps/dashboard',
      );
    });
  });

  group('OpenCI.createEnvFile', () {
    final ci = OpenCI(
      workflowName: 'test',
      ciTriggers: const [],
      workspacePath: '/tmp',
    );

    Future<File> createFile([List<Secret> env = const []]) async {
      final file = await ci.createEnvFile(env);
      addTearDown(() async {
        if (await file.exists()) await file.delete();
      });
      return file;
    }

    test('writes only the selected environment variables', () async {
      final file = await createFile(const [Secret('PATH')]);

      expect(jsonDecode(await file.readAsString()), {
        'PATH': Platform.environment['PATH'],
      });
    });

    test('writes an empty JSON object when no secrets are selected', () async {
      final file = await createFile();

      expect(jsonDecode(await file.readAsString()), <String, String>{});
    });

    test('creates a distinct file on each call', () async {
      final first = await createFile();
      final second = await createFile();

      expect(second.path, isNot(first.path));
    });

    test('uses the .json extension', () async {
      final file = await createFile();

      expect(file.path, endsWith('.json'));
    });

    test('restricts read and write access to the owner', () async {
      final file = await createFile();

      expect((await file.stat()).modeString(), 'rw-------');
    });

    test('allows the caller to delete the file', () async {
      final file = await createFile();

      await file.delete();

      expect(await file.exists(), isFalse);
    });

    test('rejects unset secrets', () async {
      await expectLater(
        ci.createEnvFile(const [Secret('OPENCI_UNSET_TEST_73B59C')]),
        throwsStateError,
      );
    });
  });

  group('OpenCI.placeFileFromBase64', () {
    late Directory workspace;
    late OpenCI ci;

    setUp(() async {
      workspace = await Directory.systemTemp.createTemp(
        'openci-place-file-',
      );
      ci = OpenCI(
        workflowName: 'test',
        ciTriggers: const [CITrigger.push(branch: 'test')],
        workspacePath: workspace.path,
        currentWorkingDirectory: 'another-directory',
      );
    });

    tearDown(() => workspace.delete(recursive: true));

    test(
      'creates parent directories and restores text relative to the workspace',
      () async {
        const content = '// Firebase設定\nconst projectId = "test-project";\n';

        await ci.placeFileFromBase64(
          dir: const WorkspaceDirectory('apps/dashboard/lib'),
          fileName: 'firebase_options.dart',
          base64Content: base64Encode(utf8.encode(content)),
        );

        expect(
          await File(
            '${workspace.path}/apps/dashboard/lib/firebase_options.dart',
          ).readAsString(),
          content,
        );
        expect(
          Directory('${workspace.path}/another-directory').existsSync(),
          isFalse,
        );
      },
    );

    test('preserves binary bytes without decoding them as text', () async {
      final bytes = List<int>.generate(256, (index) => index);

      await ci.placeFileFromBase64(
        dir: const WorkspaceDirectory('signing'),
        fileName: 'certificate.p12',
        base64Content: base64Encode(bytes),
      );

      expect(
        await File('${workspace.path}/signing/certificate.p12').readAsBytes(),
        bytes,
      );
    });

    test(
      'overwrites an existing file without leaving old trailing bytes',
      () async {
        final file = File('${workspace.path}/config.txt');
        await file.writeAsString(
          'old content that is longer than the replacement',
        );

        await ci.placeFileFromBase64(
          dir: const WorkspaceDirectory('.'),
          fileName: 'config.txt',
          base64Content: base64Encode(utf8.encode('new')),
        );

        expect(await file.readAsString(), 'new');
      },
    );

    test('accepts empty Base64 as an empty file', () async {
      await ci.placeFileFromBase64(
        dir: const WorkspaceDirectory('.'),
        fileName: 'empty.txt',
        base64Content: '',
      );

      expect(await File('${workspace.path}/empty.txt').readAsBytes(), isEmpty);
    });

    for (final fileExists in [false, true]) {
      test(
        'invalid Base64 preserves the filesystem (existing file: $fileExists)',
        () async {
          final file = File('${workspace.path}/config/private.txt');
          if (fileExists) {
            await file.parent.create();
            await file.writeAsString('previous content');
          }

          await expectLater(
            ci.placeFileFromBase64(
              dir: const WorkspaceDirectory('config'),
              fileName: 'private.txt',
              base64Content: 'private-base64-content!!!',
            ),
            throwsA(
              isA<FormatException>()
                  .having(
                    (error) => error.message,
                    'message',
                    'Invalid Base64 content.',
                  )
                  .having((error) => error.source, 'source', isNull)
                  .having(
                    (error) => error.toString(),
                    'diagnostic',
                    isNot(contains('private-base64-content')),
                  ),
            ),
          );

          if (fileExists) {
            expect(await file.readAsString(), 'previous content');
          } else {
            expect(await file.parent.exists(), isFalse);
          }
        },
      );
    }

    test('propagates filesystem errors when a parent path is a file', () async {
      final parentFile = File('${workspace.path}/blocked');
      await parentFile.writeAsString('keep');

      await expectLater(
        ci.placeFileFromBase64(
          dir: const WorkspaceDirectory('blocked'),
          fileName: 'config.txt',
          base64Content: base64Encode(utf8.encode('new')),
        ),
        throwsA(isA<FileSystemException>()),
      );

      expect(await parentFile.readAsString(), 'keep');
    });
  });

  group('OpenCI.init', () {
    test('retains the selected FlutterVersion and defaults to null', () async {
      final selected = await OpenCI.init(
        workflowName: 'Pinned SDK',
        ciTriggers: [],
        flutterVersion: .v3_47_8,
      );
      final imageDefault = await OpenCI.init(
        workflowName: 'Image SDK',
        ciTriggers: [],
      );

      expect(selected.flutterVersion, FlutterVersion.v3_47_8);
      expect(imageDefault.flutterVersion, isNull);
    });

    test(
      'PR auto cancellation defaults to on and can be disabled',
      () async {
        final workflow = OpenCI(
          workflowName: 'CI',
          ciTriggers: const [],
          workspacePath: '.',
        );
        final defaultCI = await OpenCI.init(
          workflowName: 'CI',
          ciTriggers: const [],
        );
        final disabledCI = await OpenCI.init(
          workflowName: 'CI',
          ciTriggers: const [],
          cancelPreviousRuns: false,
        );
        expect(workflow.cancelPreviousRuns, isTrue);
        expect(defaultCI.cancelPreviousRuns, isTrue);
        expect(disabledCI.cancelPreviousRuns, isFalse);
      },
    );
    test('retains all configured triggers as an immutable snapshot', () async {
      final triggers = [
        const CITrigger.pullRequest(branch: 'develop'),
        const CITrigger.push(branch: 'develop'),
      ];
      final ci = await OpenCI.init(
        workflowName: 'Dashboard CI',
        ciTriggers: triggers,
      );
      triggers.clear();

      expect(ci.ciTriggers, const [
        CITrigger.pullRequest(branch: 'develop'),
        CITrigger.push(branch: 'develop'),
      ]);
      expect(() => ci.ciTriggers.clear(), throwsUnsupportedError);
    });

    test('initializes with default current directory as workspace', () async {
      final ci = await OpenCI.init(
        workflowName: 'Test Workflow',
        ciTriggers: const [CITrigger.push(branch: 'main')],
      );

      expect(ci.workflowName, 'Test Workflow');
      expect(ci.workspacePath, Directory.current.path);
    });

    test('initializes with custom workspace path', () async {
      final customPath = '${Directory.systemTemp.path}/custom_workspace';
      final ci = await OpenCI.init(
        workflowName: 'Test Workflow',
        ciTriggers: const [CITrigger.push(branch: 'main')],
        workspacePath: customPath,
      );

      expect(ci.workspacePath, customPath);
    });
  });
}
