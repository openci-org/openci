import 'dart:convert';

import 'package:dashboard/dashboard/flow_spec.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final ci = FlowSpec(
    name: '  Flutter の CI  ',
    branch: 'release/next-1.0_0',
    push: [FlowStep.web, FlowStep.apk],
    pullRequest: [FlowStep.format, FlowStep.analyze, FlowStep.test],
  );

  test('trims the name and round-trips the exact ordered JSON schema', () {
    expect(ci.toJson(), {
      'name': 'Flutter の CI',
      'branch': 'release/next-1.0_0',
      'push': ['web', 'apk'],
      'pullRequest': ['format', 'analyze', 'test'],
    });
    final decoded = FlowSpec.fromJson(jsonDecode(jsonEncode(ci)));
    expect(decoded.code, ci.code);
    expect(decoded.toJson(), ci.toJson());
  });

  test('copyWith and JSON serialization do not expose mutable state', () {
    final steps = [FlowStep.test];
    final changed = ci.copyWith(push: steps);
    steps.clear();
    (changed.toJson()['push'] as List).clear();
    expect(changed.push, [FlowStep.test]);
    expect(changed.pullRequest, ci.pullRequest);
    expect(ci.push, [FlowStep.web, FlowStep.apk]);
    expect(changed.push.clear, throwsUnsupportedError);
    expect(changed.pullRequest.clear, throwsUnsupportedError);
  });

  test('rejects malformed JSON, unknown calls, empty and duplicate steps', () {
    for (final json in [
      {...ci.toJson()}..remove('push'),
      {...ci.toJson(), 'code': 'print("not a step")'},
      {...ci.toJson(), 'name': null},
      {...ci.toJson(), 'branch': 3},
      {...ci.toJson(), 'push': 'web'},
      {
        ...ci.toJson(),
        'pullRequest': [null],
      },
      {
        ...ci.toJson(),
        'push': ['ci.run("flutter test")'],
      },
      {
        ...ci.toJson(),
        'push': ['apk', 'apk'],
      },
      {
        ...ci.toJson(),
        'pullRequest': ['test', 'test'],
      },
      {...ci.toJson(), 'push': List.filled(7, 'format')},
      {...ci.toJson(), 'push': [], 'pullRequest': []},
    ]) {
      expect(() => FlowSpec.fromJson(json), throwsFormatException);
    }
    expect(() => ci.copyWith(push: [], pullRequest: []), throwsFormatException);
  });

  test('accepts bounded Unicode names and safely quotes Dart source', () {
    expect(ci.copyWith(name: '🪷' * 64).name.runes.length, 64);
    for (final name in [
      '',
      '   ',
      '名' * 65,
      'CI\r\n',
      '\tCI',
      'A\x00B',
      'A\x7fB',
      'A\x85B',
      'A\u2028B',
      'A\u202eB',
      'A\u2067B',
      'A\ud800B',
    ]) {
      expect(() => ci.copyWith(name: name), throwsFormatException);
    }
    final quoted = ci.copyWith(name: r'"\${call()} $input').code;
    expect(quoted, contains(r'workflowName: "\"\\\${call()} \$input",'));
  });

  test('allows concrete git branches and rejects globs and malformed refs', () {
    expect(ci.copyWith(branch: 'a' * 128).branch.length, 128);
    for (final branch in [
      '',
      'a' * 129,
      'HEAD',
      '-flag',
      'main.',
      'foo..bar',
      'a/../b',
      'a/.hidden',
      'a.lock/b',
      'a/b.lock',
      'a//b',
      '/main',
      'main/',
      'main ',
      'main\n',
      'release/*',
      'dev?',
      'a[b]',
      'a\\b',
      "main');",
    ]) {
      expect(() => ci.copyWith(branch: branch), throwsFormatException);
    }
  });

  test('emits separate ordered SDK calls for each enabled event', () {
    expect(ci.code, contains('machine: MachineType.linuxMedium,'));
    expect(ci.code, contains("CITrigger.push(branch: 'release/next-1.0_0')"));
    expect(
      ci.code,
      contains("CITrigger.pullRequest(branch: 'release/next-1.0_0')"),
    );
    expect(
      ci.code,
      contains('''
  if (ci.context is PushContext) {
    await ci.flutter.buildWeb(wasm: false, noPub: true);
    await ci.flutter.buildApk();
  } else if (ci.context is PullRequestContext) {
    await ci.dart.checkFormat();
    await ci.flutter.staticAnalysis(noPub: true);
    await ci.flutter.unitTests(noPub: true);
  }'''),
    );
    expect(ci.code, isNot(contains('ci.run(')));
  });

  test('wraps long arguments without splitting the planner literals', () {
    final name = '名' * 64;
    final branch = 'a' * 60;
    final code = ci.copyWith(name: name, branch: branch).code;
    expect(code, contains('workflowName:\n        "$name",'));
    expect(code, contains("CITrigger.push(\n        branch: '$branch',"));
    expect(
      code,
      contains("CITrigger.pullRequest(\n        branch: '$branch',"),
    );
  });

  test(
    'only includes configured triggers and selects macOS for iOS archives',
    () {
      final ios = ci.copyWith(push: [FlowStep.ios], pullRequest: []);
      expect(ios.code, contains('MachineType.macOsLatest'));
      expect(ios.code, contains('await ci.flutter.buildIosArchive();'));
      expect(ios.code, isNot(contains('CITrigger.pullRequest(')));
      expect(ios.code, isNot(contains('ci.context')));
      final pr = ci.copyWith(push: []);
      expect(pr.code, isNot(contains('CITrigger.push(')));
      expect(pr.code, contains('CITrigger.pullRequest('));
      expect(
        ci.copyWith(pullRequest: [FlowStep.ios]).code,
        contains('MachineType.macOsLatest'),
      );
    },
  );
}
