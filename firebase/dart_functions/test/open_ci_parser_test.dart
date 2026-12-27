import 'package:openci_dart_functions/src/open_ci_parser.dart';
import 'package:test/test.dart';

void main() {
  group('ForkCITrigger.pullRequest', () {
    test('defaults to all base branches and only matches fork events', () {
      final fork = _parseTrigger('const ForkCITrigger.pullRequest()')!;
      final regular = _parseTrigger("CITrigger.pullRequest(branch: '*')")!;
      expect(fork.ciTriggers.single.type, 'forkPullRequest');
      expect(
        fork.matches(eventType: 'fork_pull_request', branch: 'main'),
        isTrue,
      );
      expect(fork.matches(eventType: 'pull_request', branch: 'main'), isFalse);
      expect(
        regular.matches(eventType: 'fork_pull_request', branch: 'main'),
        isFalse,
      );
    });

    test('filters the target branch and changed paths', () {
      final trigger = _parseTrigger(
        "sdk.ForkCITrigger.pullRequest(branch: 'release/*', triggerPaths: ['lib/**'])",
      )!.ciTriggers.single;
      expect(
        trigger.matches(eventType: 'fork_pull_request', branch: 'release/v1'),
        isTrue,
      );
      expect(
        trigger.matches(eventType: 'fork_pull_request', branch: 'main'),
        isFalse,
      );
      expect(trigger.matchesChangedFiles(['lib/main.dart']), isTrue);
      expect(trigger.matchesChangedFiles(['README.md']), isFalse);
    });

    test('supports pathsIgnore on a fork-only workflow', () {
      final workflow = _parseTrigger(
        "ForkCITrigger.pullRequest(pathsIgnore: ['docs/**']), "
        "ForkCITrigger.pullRequest(branch: 'develop')",
      )!;
      final trigger = workflow.ciTriggers.first;
      expect(trigger.matchesChangedFiles(['docs/a.md']), isFalse);
      expect(trigger.matchesChangedFiles(['docs/a.md', 'lib/a.dart']), isTrue);
    });

    for (final triggers in [
      "CITrigger.push(branch: '*'), ForkCITrigger.pullRequest()",
      "ForkCITrigger.pullRequest(), CITrigger.pullRequest(branch: '*')",
      'ForkCITrigger.pullRequest(), CITrigger.release()',
      'ForkCITrigger.pullRequest(branch: dynamicBranch)',
      "ForkCITrigger.pullRequest(branch: '')",
      "ForkCITrigger.pullRequest('main')",
      "ForkCITrigger.pullRequest(tag: '*')",
      "ForkCITrigger.pullRequest(branch: 'main', branch: '*')",
      "ForkCITrigger.pullRequest(triggerPaths: ['lib/**'], pathsIgnore: ['docs/**'])",
    ]) {
      test('rejects $triggers', () {
        expect(
          () => _parseTrigger(triggers),
          throwsA(isA<WorkflowConfigurationException>()),
        );
      });
    }

    test('rejects unsupported constructor combinations', () {
      expect(_parseTrigger("ForkCITrigger.push(branch: '*')"), isNull);
      expect(_parseTrigger('CITrigger.forkPullRequest()'), isNull);
    });
  });

  group('workflow machine', () {
    for (final entry in {
      'MachineType.linuxMedium': 'linux-medium',
      '(sdk.MachineType.linuxMedium)': 'linux-medium',
      '.linuxMedium': 'linux-medium',
      'MachineType.linuxLarge': 'linux-large',
      '(sdk.MachineType.linuxLarge)': 'linux-large',
      '.linuxLarge': 'linux-large',
      'MachineType.macOsLatest': 'macos-latest',
      'existingMachineVariable': 'macos-latest',
      'legacyConfig.machine()': 'macos-latest',
    }.entries) {
      test('parses ${entry.key}', () {
        final workflow = parseOpenCIWorkflow(
          "void main() { OpenCI.init(workflowName: 'CI', ciTriggers: [], machine: ${entry.key}); }",
          'ci.dart',
        )!;
        expect(workflow.machine.runsOn, entry.value);
      });
    }
    for (final source in [
      'MachineType.linuxSmall',
      '.linuxSmall',
      'MachineType.linuxLatest',
      '(sdk.MachineType.linuxLatest)',
      '.linuxLatest',
      'MachineType.linuxLatest(cpu: 1)',
      '.linuxSmall(cpu: 2)',
      'MachineType.linuxMedium()',
      '(MachineType.linuxSmall)(cpu: 4)',
      'sdk.MachineType.linuxMedium.call(cpu: 2)',
      'const MachineType.linuxLatest(cpu: 1)',
    ]) {
      test('reports invalid machine request $source', () {
        expect(
          () => parseOpenCIWorkflow(
            "void main() { OpenCI.init(workflowName: 'CI', ciTriggers: [], machine: $source); }",
            'ci.dart',
          ),
          throwsA(isA<WorkflowConfigurationException>()),
        );
      });
    }
    test('reports an unknown MachineType member', () {
      expect(
        () => parseOpenCIWorkflow(
          "void main() { OpenCI.init(workflowName: 'CI', ciTriggers: [], machine: MachineType.unknown); }",
          'ci.dart',
        ),
        throwsA(isA<WorkflowConfigurationException>()),
      );
    });
  });

  group('release publication', () {
    for (final expression in [
      'CITrigger.release()',
      'const CITrigger.release()',
      "CITrigger.release(tag: 'v*')",
    ]) {
      test('parses $expression independently of push and PR triggers', () {
        final workflow = parseOpenCIWorkflow(
          "void main() { OpenCI.init(workflowName: 'CD', ciTriggers: [$expression]); }",
          'cd.dart',
        )!;
        expect(
          workflow.matches(eventType: 'release', branch: 'v1.2.0'),
          isTrue,
        );
        expect(workflow.matches(eventType: 'push', branch: 'v1.2.0'), isFalse);
        expect(
          workflow.matches(eventType: 'push', branch: 'refs/tags/v1.2.0'),
          isFalse,
        );
        expect(
          workflow.matches(eventType: 'pull_request', branch: 'v1.2.0'),
          isFalse,
        );
        expect(workflow.ciTriggers.single.triggerPaths, isNull);
        if (expression.contains('tag:')) {
          expect(
            workflow.matches(eventType: 'release', branch: 'nightly'),
            isFalse,
          );
        }
      });
    }
    for (final args in [
      "tag: ''",
      'tag: tagName',
      'tag: null',
      "branch: 'main'",
      "triggerPaths: ['lib/**']",
      "pathsIgnore: ['docs/**']",
    ]) {
      test('rejects unsupported or nonliteral release arguments: $args', () {
        expect(
          () => parseOpenCIWorkflow(
            "void main() { OpenCI.init(workflowName: 'CD', ciTriggers: [CITrigger.release($args)]); }",
            'cd.dart',
          ),
          throwsA(isA<WorkflowConfigurationException>()),
        );
      });
    }
  });
  group('flutterVersion', () {
    for (final (preset, version) in [
      ('FlutterVersion.v3_44_8', '3.44.8'),
      ('.v3_47_8', '3.47.8'),
      ('.v3_50_3', '3.50.3'),
      ('(sdk.FlutterVersion.v3_47_8)', '3.47.8'),
      ('FlutterVersion.v3_44_8.value', '3.44.8'),
      ('FlutterVersion.v3_47_8.value', '3.47.8'),
    ]) {
      test('resolves the Flutter version preset $preset', () {
        final workflow = parseOpenCIWorkflow('''
void main() {
  OpenCI.init(workflowName: 'CI', ciTriggers: [CITrigger.push(branch: 'main')], flutterVersion: $preset);
}
''', 'ci.dart');
        expect(workflow!.flutterVersion, version);
      });
    }
    for (final version in ['3.47.8', '3.48.0-0.1.pre']) {
      test('parses a release string from an older workflow SDK: $version', () {
        final workflow = parseOpenCIWorkflow('''
void main() {
  OpenCI.init(workflowName: 'CI', ciTriggers: [CITrigger.push(branch: 'main')], flutterVersion: '$version');
}
''', 'ci.dart');
        expect(workflow!.flutterVersion, version);
      });
    }
    for (final argument in ['', ', flutterVersion: null']) {
      test('uses the image default with "$argument"', () {
        final workflow = parseOpenCIWorkflow('''
void main() {
  OpenCI.init(workflowName: 'CI', ciTriggers: [CITrigger.push(branch: 'main')]$argument);
}
''', 'ci.dart');
        expect(workflow!.flutterVersion, isNull);
      });
    }
    for (final value in [
      "''",
      "'stable'",
      'version',
      'FlutterVersion.v99_0_0',
      '.v99_0_0',
      'FlutterVersion.v99_0_0.value',
      'FlutterVersion.v3_47_8.name',
      'OtherVersion.v3_47_8',
      'OtherVersion.v3_47_8.value',
      r"'3.47.$patch'",
      "'3.47.8; id'",
      r"'3.47.8\n'",
    ]) {
      test('rejects invalid or dynamic releases: $value', () {
        expect(
          () => parseOpenCIWorkflow('''
void main() {
  OpenCI.init(workflowName: 'CI', ciTriggers: [CITrigger.push(branch: 'main')], flutterVersion: $value);
}
''', 'ci.dart'),
          throwsA(
            isA<WorkflowConfigurationException>().having(
              (error) => error.message,
              'message',
              contains('ci.dart: flutterVersion'),
            ),
          ),
        );
      });
    }
  });

  group('parseOpenCIWorkflow', () {
    for (final args in [
      "workflowName: 'CI'",
      "ciTriggers: [CITrigger.push(branch: 'main')]",
      "workflowName: 'CI', ciTriggers: [CITrigger.push()]",
      "workflowName: 'CI', ciTriggers: [CITrigger.unknown(branch: 'main')]",
      "workflowName: 'CI', ciTriggers: [SomethingElse.push(branch: 'main')]",
      "workflowName: 'CI', ciTriggers: [const SomethingElse.push(branch: 'main')]",
      "workflowName: 'CI', ciTriggers: CITrigger.push(branch: 'main')",
      "workflowName: 'CI', ciTriggers: triggers",
      "workflowName: 'CI', ciTriggers: [CITrigger.push(branch: 'main'), trigger]",
      "workflowName: 'CI', ciTriggers: [CITrigger.push(branch: 'main'), ...triggers]",
      "workflowName: 'CI', ciTriggers: [if (enabled) CITrigger.push(branch: 'main')]",
      "workflowName: 'CI', ciTriggers: [CITrigger.push(branch: 'main'), CITrigger.pullRequest()]",
      "workflowName: name, ciTriggers: [CITrigger.push(branch: 'main')]",
      r"workflowName: 'CI $name', ciTriggers: [CITrigger.push(branch: 'main')]",
      r"workflowName: 'CI', ciTriggers: [CITrigger.push(branch: 'release/$version')]",
    ]) {
      test('does not schedule an incomplete or dynamic definition: $args', () {
        final workflow = parseOpenCIWorkflow(
          'void main() { OpenCI.init($args); }',
          'ci.dart',
        );

        expect(workflow, isNull);
      });
    }

    test('ignores unrelated init calls and workflow text in comments', () {
      final workflow = parseOpenCIWorkflow('''
        // OpenCI.init(workflowName: 'Comment', ciTriggers: [CITrigger.push(branch: '*')]);
        void main() {
          SomethingElse.init(workflowName: 'Other', ciTriggers: [CITrigger.push(branch: '*')]);
        }
      ''', 'ci.dart');

      expect(workflow, isNull);
    });

    test('successfully parses OpenCI.init with push trigger', () {
      const source = '''
import 'package:openci_workflow/openci_workflow.dart';

Future<void> main() async {
  final openCI = await OpenCI.init(
    workflowName: 'Unit Tests',
    ciTriggers: [CITrigger.push(branch: 'main')],
  );

  await openCI.flutter.unitTests();
}
''';

      final workflow = parseOpenCIWorkflow(source, 'unit_test.dart');

      expect(workflow, isNotNull);
      expect(workflow!.workflowName, equals('Unit Tests'));
      expect(workflow.workflowFileName, equals('unit_test.dart'));
      expect(workflow.ciTriggers.single.type, equals('push'));
      expect(workflow.ciTriggers.single.branch, equals('main'));
    });

    test('successfully parses OpenCI.init with pullRequest trigger', () {
      const source = '''
import 'package:openci_workflow/openci_workflow.dart';

Future<void> main() async {
  final openCI = await OpenCI.init(
    workflowName: 'PR Check',
    ciTriggers: [CITrigger.pullRequest(branch: 'feature/*')],
  );
}
''';

      final workflow = parseOpenCIWorkflow(source, 'pr_check.dart');

      expect(workflow, isNotNull);
      expect(workflow!.workflowName, equals('PR Check'));
      expect(workflow.workflowFileName, equals('pr_check.dart'));
      expect(workflow.ciTriggers.single.type, equals('pullRequest'));
      expect(workflow.ciTriggers.single.branch, equals('feature/*'));
    });

    test('matches both pull requests and pushes with multiple triggers', () {
      final workflow = parseOpenCIWorkflow('''
Future<void> main() async {
  await OpenCI.init(
    workflowName: 'Dashboard CI',
    ciTriggers: [
      CITrigger.pullRequest(branch: 'develop'),
      CITrigger.push(branch: 'develop'),
    ],
  );
}
''', 'dashboard_ci.dart');

      expect(workflow, isNotNull);
      expect(workflow!.ciTriggers, hasLength(2));
      expect(
        workflow.matches(eventType: 'pull_request', branch: 'develop'),
        isTrue,
      );
      expect(workflow.matches(eventType: 'push', branch: 'develop'), isTrue);
      expect(workflow.matches(eventType: 'push', branch: 'main'), isFalse);
      expect(
        workflow.matches(eventType: 'pull_request', branch: 'main'),
        isFalse,
      );
    });

    for (final triggers in [
      "const [CITrigger.push(branch: 'main')]",
      "[const CITrigger.push(branch: 'main')]",
      "<CITrigger>[CITrigger.push(branch: 'main')]",
      "const <CITrigger>[CITrigger.push(branch: 'main')]",
    ]) {
      test('parses constant and typed triggers: $triggers', () {
        final workflow = parseOpenCIWorkflow('''
void main() {
  OpenCI.init(workflowName: 'CI', ciTriggers: $triggers);
}
''', 'ci.dart');

        expect(workflow, isNotNull);
        expect(workflow!.matches(eventType: 'push', branch: 'main'), isTrue);
        expect(workflow.matches(eventType: 'push', branch: 'develop'), isFalse);
      });
    }

    for (final invocation in [
      "GenuineCI.init(workflowName: 'CI', ciTriggers: [CITrigger.push(branch: 'main')])",
      "OpenCI.init(workflowName: 'CI', ciTrigger: CITrigger.push(branch: 'main'))",
      "GenuineCi.init(workflowName: 'CI', ciTriggers: [CITrigger.push(branch: 'main')])",
      "OpenCI.init(workflowName: 'CI', ciTriggers: [CiTrigger.push(branch: 'main')])",
      "OpenCI.init(workflowName: 'CI', ciTriggers: [const CiTrigger.push(branch: 'main')])",
      "OpenCI.init(workflowName: 'CI', ciTriggers: [ci.CiTrigger.push(branch: 'main')])",
      "OpenCI.init(workflowName: 'CI', ciTriggers: [const ci.CiTrigger.push(branch: 'main')])",
    ]) {
      test('does not schedule legacy syntax: $invocation', () {
        final workflow = parseOpenCIWorkflow(
          'void main() { $invocation; }',
          'ci.dart',
        );

        expect(workflow, isNull);
      });
    }

    for (final constructorPrefix in ['', 'const ']) {
      test(
        'parses ${constructorPrefix}trigger constructors with an import prefix',
        () {
          final workflow = parseOpenCIWorkflow('''
import 'package:openci_workflow/openci_workflow.dart' show OpenCI;
import 'package:openci_workflow/openci_workflow.dart' as ci;

Future<void> main() async {
  await OpenCI.init(
    workflowName: 'CI',
    ciTriggers: <ci.CITrigger>[
      ${constructorPrefix}ci.CITrigger.pullRequest(branch: 'develop'),
      ${constructorPrefix}ci.CITrigger.push(branch: 'release/*'),
    ],
  );
}
''', 'ci.dart');

          expect(workflow, isNotNull);
          expect(workflow!.ciTriggers, hasLength(2));
          expect(
            workflow.matches(eventType: 'pull_request', branch: 'develop'),
            isTrue,
          );
          expect(
            workflow.matches(eventType: 'push', branch: 'release/v1'),
            isTrue,
          );
          expect(
            workflow.matches(eventType: 'push', branch: 'develop'),
            isFalse,
          );
          expect(
            workflow.matches(eventType: 'pull_request', branch: 'release/v1'),
            isFalse,
          );
        },
      );
    }

    test('an empty trigger list never matches an event', () {
      final workflow = parseOpenCIWorkflow('''
void main() {
  OpenCI.init(workflowName: 'CI', ciTriggers: []);
}
''', 'ci.dart');

      expect(workflow, isNotNull);
      expect(workflow!.ciTriggers, isEmpty);
      expect(workflow.matches(eventType: 'push', branch: 'main'), isFalse);
      expect(
        workflow.matches(eventType: 'pull_request', branch: 'main'),
        isFalse,
      );
    });
  });

  group('triggerPaths', () {
    for (final type in ['push', 'pullRequest']) {
      test('$type honors paths from older workflow SDKs', () {
        final trigger = _parseTrigger(
          "CITrigger.$type(branch: 'main', paths: ['lib/**'])",
        )!.ciTriggers.single;

        expect(trigger.matchesChangedFiles(['lib/main.dart']), isTrue);
        expect(trigger.matchesChangedFiles(['README.md']), isFalse);
      });

      test('$type rejects both names for the inclusion filter', () {
        expect(
          () => _parseTrigger(
            "CITrigger.$type(branch: 'main', paths: null, triggerPaths: ['lib/**'])",
          ),
          throwsA(
            isA<WorkflowConfigurationException>().having(
              (error) => error.message,
              'message',
              contains('multiple inclusion filters: paths, triggerPaths'),
            ),
          ),
        );
      });

      for (final argument in ['', ', triggerPaths: null']) {
        test('$type keeps existing behavior with "$argument"', () {
          final workflow = _parseTrigger(
            "CITrigger.$type(branch: 'main'$argument)",
          );

          expect(workflow, isNotNull);
          expect(workflow!.ciTriggers.single.triggerPaths, isNull);
          expect(
            workflow.matches(
              eventType: type == 'push' ? 'push' : 'pull_request',
              branch: 'main',
            ),
            isTrue,
          );
        });
      }

      for (final (constructor, listPrefix, filterFirst) in [
        ('CITrigger', '', false),
        ('const CITrigger', 'const ', true),
        ('ci.CITrigger', '<String>', true),
        ('const ci.CITrigger', 'const <String>', false),
      ]) {
        test('$type reads $constructor with $listPrefix lists', () {
          final condition =
              "triggerPaths: $listPrefix['apps/**', 'packages/*/pubspec.yaml', 'pubspec.lock']";
          final args = filterFirst
              ? "$condition, branch: 'main'"
              : "branch: 'main', $condition";
          final workflow = _parseTrigger('$constructor.$type($args)');

          expect(workflow, isNotNull);
          final trigger = workflow!.ciTriggers.single;
          expect(trigger.type, type);
          expect(trigger.branch, 'main');
          expect(trigger.triggerPaths, [
            'apps/**',
            'packages/*/pubspec.yaml',
            'pubspec.lock',
          ]);
        });
      }

      test('$type preserves escaped glob characters', () {
        final workflow = _parseTrigger(
          "CITrigger.$type(branch: 'main', triggerPaths: [r'\\*.dart'])",
        );

        expect(workflow!.ciTriggers.single.triggerPaths, [r'\*.dart']);
      });

      for (final value in [
        '[]',
        'const <String>[]',
        'paths',
        '[path]',
        '[42]',
        '[null]',
        '[...paths]',
        "[if (enabled) 'apps/**']",
        '[for (final path in paths) path]',
        r"['apps/$name/**']",
        "['apps/' + '**']",
        "['']",
        "['   ']",
        "['/apps/**']",
        "['C:/apps/**']",
        r"[r'C:\apps\**']",
        "['../apps/**']",
        "['apps/../packages/**']",
        "['!apps/**']",
        "['apps/[']",
        "['apps/{']",
      ]) {
        test('$type rejects $value with workflow and trigger context', () {
          expect(
            () => _parseTrigger(
              "CITrigger.$type(branch: 'main', triggerPaths: $value)",
            ),
            throwsA(
              isA<WorkflowConfigurationException>().having(
                (error) => error.message,
                'message',
                allOf(
                  contains('ci.dart'),
                  contains('CITrigger.$type.triggerPaths'),
                ),
              ),
            ),
          );
        });
      }
    }
  });

  group('pathsIgnore', () {
    for (final type in ['push', 'pullRequest']) {
      test('$type reads a const exclusion filter', () {
        final trigger = _parseTrigger(
          "const CITrigger.$type(pathsIgnore: ['docs/**'], branch: 'main', triggerPaths: null)",
        )!.ciTriggers.single;

        expect(trigger.pathsIgnore, ['docs/**']);
        expect(trigger.hasPathFilter, isTrue);
      });

      test('$type treats a null exclusion filter as omitted', () {
        final trigger = _parseTrigger(
          "CITrigger.$type(branch: 'main', pathsIgnore: null)",
        )!.ciTriggers.single;

        expect(trigger.hasPathFilter, isFalse);
      });

      for (final name in ['triggerPaths', 'paths']) {
        test('$type rejects $name together with pathsIgnore', () {
          expect(
            () => _parseTrigger(
              "CITrigger.$type(branch: 'main', $name: ['lib/**'], pathsIgnore: ['docs/**'])",
            ),
            throwsA(
              isA<WorkflowConfigurationException>().having(
                (error) => error.message,
                'message',
                contains('CITrigger.$type accepts either $name or pathsIgnore'),
              ),
            ),
          );
        });
      }
    }

    for (final value in ['[]', 'patterns', "['../docs/**']", "['!docs/**']"]) {
      test('rejects invalid exclusion patterns: $value', () {
        expect(
          () => _parseTrigger(
            "CITrigger.push(branch: 'main', pathsIgnore: $value)",
          ),
          throwsA(
            isA<WorkflowConfigurationException>().having(
              (error) => error.message,
              'message',
              contains('ci.dart: CITrigger.push.pathsIgnore'),
            ),
          ),
        );
      });
    }
  });

  group('ParsedCITrigger.matchesChangedFiles', () {
    test('accepts all changes when triggerPaths is omitted', () {
      const trigger = ParsedCITrigger(type: 'push', branch: 'main');

      expect(trigger.matchesChangedFiles(['README.md']), isTrue);
      expect(trigger.matchesChangedFiles([]), isTrue);
    });

    test('matches an exact repository-relative path', () {
      const trigger = ParsedCITrigger(
        type: 'push',
        branch: 'main',
        triggerPaths: ['pubspec.lock'],
      );

      expect(trigger.matchesChangedFiles(['pubspec.lock']), isTrue);
      expect(trigger.matchesChangedFiles(['nested/pubspec.lock']), isFalse);
      expect(trigger.matchesChangedFiles(['pubspec.lock.backup']), isFalse);
    });

    test('a single star matches within one path segment', () {
      const trigger = ParsedCITrigger(
        type: 'push',
        branch: 'main',
        triggerPaths: ['packages/*/pubspec.yaml'],
      );

      expect(
        trigger.matchesChangedFiles(['packages/openci_shared/pubspec.yaml']),
        isTrue,
      );
      expect(
        trigger.matchesChangedFiles([
          'packages/openci_shared/example/pubspec.yaml',
        ]),
        isFalse,
      );
      expect(trigger.matchesChangedFiles(['packages/pubspec.yaml']), isFalse);
    });

    test('a trailing double star matches files at any depth', () {
      const trigger = ParsedCITrigger(
        type: 'push',
        branch: 'main',
        triggerPaths: ['apps/dashboard/**'],
      );

      expect(
        trigger.matchesChangedFiles(['apps/dashboard/pubspec.yaml']),
        isTrue,
      );
      expect(
        trigger.matchesChangedFiles(['apps/dashboard/lib/src/main.dart']),
        isTrue,
      );
      expect(
        trigger.matchesChangedFiles(['apps/dashboard_other/lib/main.dart']),
        isFalse,
      );
    });

    test('double star matches zero or more directories below a prefix', () {
      const trigger = ParsedCITrigger(
        type: 'push',
        branch: 'main',
        triggerPaths: ['apps/**/pubspec.yaml'],
      );

      expect(trigger.matchesChangedFiles(['apps/pubspec.yaml']), isTrue);
      expect(
        trigger.matchesChangedFiles(['apps/dashboard/pubspec.yaml']),
        isTrue,
      );
      expect(
        trigger.matchesChangedFiles(['apps/dashboard/example/pubspec.yaml']),
        isTrue,
      );
      expect(trigger.matchesChangedFiles(['packages/pubspec.yaml']), isFalse);
    });

    test('a leading double star also matches files at the repository root', () {
      const trigger = ParsedCITrigger(
        type: 'push',
        branch: 'main',
        triggerPaths: ['**/*.dart'],
      );

      expect(trigger.matchesChangedFiles(['main.dart']), isTrue);
      expect(trigger.matchesChangedFiles(['lib/main.dart']), isTrue);
      expect(
        trigger.matchesChangedFiles(['apps/dashboard/lib/main.dart']),
        isTrue,
      );
      expect(trigger.matchesChangedFiles(['main.txt']), isFalse);
    });

    test('matches directory and file names case-sensitively', () {
      const trigger = ParsedCITrigger(
        type: 'push',
        branch: 'main',
        triggerPaths: ['apps/**/README.md'],
      );

      expect(trigger.matchesChangedFiles(['apps/dashboard/README.md']), isTrue);
      expect(
        trigger.matchesChangedFiles(['Apps/dashboard/README.md']),
        isFalse,
      );
      expect(
        trigger.matchesChangedFiles(['apps/dashboard/readme.md']),
        isFalse,
      );
    });

    test('accepts any matching pattern and changed file', () {
      const trigger = ParsedCITrigger(
        type: 'push',
        branch: 'main',
        triggerPaths: ['apps/dashboard/**', 'pubspec.lock'],
      );

      expect(
        trigger.matchesChangedFiles(['README.md', 'pubspec.lock']),
        isTrue,
      );
      expect(trigger.matchesChangedFiles(['apps/dashboard/main.dart']), isTrue);
      expect(
        trigger.matchesChangedFiles(['README.md', 'apps/worker/main.dart']),
        isFalse,
      );
    });

    test('rejects an empty diff when triggerPaths is configured', () {
      const trigger = ParsedCITrigger(
        type: 'push',
        branch: 'main',
        triggerPaths: ['**'],
      );

      expect(trigger.matchesChangedFiles([]), isFalse);
    });

    test('matches escaped glob characters from a parsed trigger literally', () {
      final workflow = _parseTrigger(
        r"CITrigger.push(branch: 'main', triggerPaths: [r'\*.dart'])",
      )!;
      final trigger = workflow.ciTriggers.single;

      expect(trigger.matchesChangedFiles(['*.dart']), isTrue);
      expect(trigger.matchesChangedFiles(['main.dart']), isFalse);
    });
  });

  group('ParsedWorkflow.matches', () {
    for (final triggerType in ['workflow_dispatch', 'pull_request']) {
      test('does not match unsupported trigger types: $triggerType', () {
        final workflow = ParsedWorkflow(
          workflowFileName: 'ci.dart',
          workflowName: 'CI',
          ciTriggers: [ParsedCITrigger(type: triggerType, branch: '*')],
        );

        expect(
          workflow.matches(eventType: triggerType, branch: 'main'),
          isFalse,
        );
      });
    }

    test('treats regex punctuation in branch patterns literally', () {
      const workflow = ParsedWorkflow(
        workflowFileName: 'ci.dart',
        workflowName: 'Release',
        ciTriggers: [
          ParsedCITrigger(type: 'push', branch: 'release/v1.2+hotfix/*'),
        ],
      );

      expect(
        workflow.matches(eventType: 'push', branch: 'release/v1.2+hotfix/test'),
        isTrue,
      );
      expect(
        workflow.matches(eventType: 'push', branch: 'release/v1x2hotfix/test'),
        isFalse,
      );
      expect(
        workflow.matches(
          eventType: 'push',
          branch: 'prefix/release/v1.2+hotfix/test',
        ),
        isFalse,
      );
      expect(
        workflow.matches(
          eventType: 'pull_request',
          branch: 'release/v1.2+hotfix/test',
        ),
        isFalse,
      );
    });

    const pushWorkflow = ParsedWorkflow(
      workflowFileName: 'deploy.dart',
      workflowName: 'Deploy',
      ciTriggers: [ParsedCITrigger(type: 'push', branch: 'main')],
    );

    const prWorkflow = ParsedWorkflow(
      workflowFileName: 'pr.dart',
      workflowName: 'PR Check',
      ciTriggers: [ParsedCITrigger(type: 'pullRequest', branch: 'feature/*')],
    );

    test('matches exact branch and event', () {
      expect(pushWorkflow.matches(eventType: 'push', branch: 'main'), isTrue);
      expect(
        pushWorkflow.matches(eventType: 'push', branch: 'develop'),
        isFalse,
      );
      expect(
        pushWorkflow.matches(eventType: 'pull_request', branch: 'main'),
        isFalse,
      );
    });

    test('matches wildcard branch pattern', () {
      expect(
        prWorkflow.matches(eventType: 'pull_request', branch: 'feature/auth'),
        isTrue,
      );
      expect(
        prWorkflow.matches(eventType: 'pull_request', branch: 'bugfix/123'),
        isFalse,
      );
    });

    test('keeps each event paired with its own branch pattern', () {
      const workflow = ParsedWorkflow(
        workflowFileName: 'ci.dart',
        workflowName: 'CI',
        ciTriggers: [
          ParsedCITrigger(type: 'pullRequest', branch: 'develop'),
          ParsedCITrigger(type: 'push', branch: 'release/*'),
        ],
      );

      expect(
        workflow.matches(eventType: 'pull_request', branch: 'develop'),
        isTrue,
      );
      expect(workflow.matches(eventType: 'push', branch: 'release/v1'), isTrue);
      expect(workflow.matches(eventType: 'push', branch: 'develop'), isFalse);
      expect(
        workflow.matches(eventType: 'pull_request', branch: 'release/v1'),
        isFalse,
      );
      expect(workflow.matches(eventType: 'issues', branch: 'develop'), isFalse);
    });
  });
}

ParsedWorkflow? _parseTrigger(String trigger) => parseOpenCIWorkflow(
  'void main() { OpenCI.init(workflowName: "CI", ciTriggers: [$trigger]); }',
  'ci.dart',
);
