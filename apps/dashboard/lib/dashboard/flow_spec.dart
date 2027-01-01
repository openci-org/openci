import 'dart:convert';

/// Only these SDK calls can be emitted by the visual editor or an AI proposal.
enum FlowStep {
  format('ci.dart.checkFormat()'),
  analyze('ci.flutter.staticAnalysis(noPub: true)'),
  test('ci.flutter.unitTests(noPub: true)'),
  apk('ci.flutter.buildApk()'),
  web('ci.flutter.buildWeb(wasm: false, noPub: true)'),
  ios('ci.flutter.buildIosArchive()');

  const FlowStep(this._call);
  final String _call;
}

final class FlowSpec {
  FlowSpec({
    required String name,
    required this.branch,
    required List<FlowStep> push,
    required List<FlowStep> pullRequest,
  }) : name = name.trim(),
       push = List.unmodifiable(push),
       pullRequest = List.unmodifiable(pullRequest) {
    if (this.name.isEmpty ||
        this.name.runes.length > 64 ||
        _unsafeName.hasMatch(name)) {
      throw const FormatException('Invalid workflow name');
    }
    if (branch.isEmpty ||
        branch.length > 128 ||
        _unsafeBranch.hasMatch(branch) ||
        branch == 'HEAD' ||
        branch.startsWith('-') ||
        branch.endsWith('.') ||
        branch.contains('..') ||
        branch
            .split('/')
            .any(
              (part) =>
                  part.isEmpty ||
                  part.startsWith('.') ||
                  part.endsWith('.lock'),
            )) {
      throw const FormatException('Invalid workflow branch');
    }
    if (push.isEmpty && pullRequest.isEmpty) {
      throw const FormatException('Select at least one workflow step');
    }
    for (final steps in [this.push, this.pullRequest]) {
      if (steps.toSet().length != steps.length) {
        throw const FormatException('Duplicate workflow step');
      }
    }
  }

  // Reject control characters, line separators and bidi overrides before
  // embedding a user-visible name in the generated Dart source.
  static final _unsafeName = RegExp(
    r'[\x00-\x1f\x7f-\x9f\u2028-\u202e\u2066-\u2069\ud800-\udfff]',
    unicode: true,
  );
  static final _unsafeBranch = RegExp(r'[^a-zA-Z0-9._/-]');

  final String name;
  final String branch;
  final List<FlowStep> push;
  final List<FlowStep> pullRequest;

  factory FlowSpec.fromJson(Map<String, dynamic> json) {
    if (json case {
      'name': final String name,
      'branch': final String branch,
      'push': final List<Object?> push,
      'pullRequest': final List<Object?> pullRequest,
    } when json.length == 4) {
      return FlowSpec(
        name: name,
        branch: branch,
        push: _decodeSteps(push),
        pullRequest: _decodeSteps(pullRequest),
      );
    }
    throw const FormatException('Invalid workflow');
  }

  static List<FlowStep> _decodeSteps(List<Object?> values) {
    if (values.length > FlowStep.values.length) {
      throw const FormatException('Too many workflow steps');
    }
    final steps = FlowStep.values.asNameMap();
    return [
      for (final value in values)
        steps[value] ?? (throw const FormatException('Invalid workflow step')),
    ];
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'branch': branch,
    'push': [for (final step in push) step.name],
    'pullRequest': [for (final step in pullRequest) step.name],
  };

  FlowSpec copyWith({
    String? name,
    String? branch,
    List<FlowStep>? push,
    List<FlowStep>? pullRequest,
  }) => FlowSpec(
    name: name ?? this.name,
    branch: branch ?? this.branch,
    push: push ?? this.push,
    pullRequest: pullRequest ?? this.pullRequest,
  );

  // The generated workflow can check its own formatting. Wrap long names and
  // refs at the standard Dart width without splitting the planner's literals.
  static String _argument(int indent, String key, String value) {
    final spaces = ' ' * indent;
    final line = '$spaces$key: $value,';
    final wrapped = '$spaces    $value,';
    return line.length > 80 && wrapped.length <= 80
        ? '$spaces$key:\n$wrapped'
        : line;
  }

  String _triggers(List<String> events) {
    final argument = "branch: '$branch'";
    final compact = '    ciTriggers: [CITrigger.${events.first}($argument)],';
    if (events.length == 1 && compact.length <= 80) return compact;
    return [
      '    ciTriggers: [',
      for (final event in events)
        if ('      CITrigger.$event($argument),'.length <= 80)
          '      CITrigger.$event($argument),'
        else ...[
          '      CITrigger.$event(',
          _argument(8, 'branch', "'$branch'"),
          '      ),',
        ],
      '    ],',
    ].join('\n');
  }

  String get code {
    // The planner reads one literal machine and trigger list before executing
    // the script. A single iOS archive therefore requires macOS for both events.
    final mac =
        push.contains(FlowStep.ios) || pullRequest.contains(FlowStep.ios);
    final events = [
      if (push.isNotEmpty) 'push',
      if (pullRequest.isNotEmpty) 'pullRequest',
    ];
    // JSON escapes quotes and backslashes. Dart additionally interpolates $.
    final literal = jsonEncode(name).replaceAll(r'$', r'\$');
    return [
      "import 'package:openci_workflow/openci_workflow.dart';",
      '',
      'Future<void> main() async {',
      '  final ci = await OpenCI.init(',
      _argument(4, 'workflowName', literal),
      '    machine: MachineType.${mac ? 'macOsLatest' : 'linuxMedium'},',
      '    flutterVersion: FlutterVersion.v3_50_3,',
      _triggers(events),
      '  );',
      '',
      if (events.length == 1)
        for (final step in [...push, ...pullRequest]) '  await ${step._call};'
      else ...[
        '  if (ci.context is PushContext) {',
        for (final step in push) '    await ${step._call};',
        '  } else if (ci.context is PullRequestContext) {',
        for (final step in pullRequest) '    await ${step._call};',
        '  } else {',
        "    throw StateError('Expected a push or pull request.');",
        '  }',
      ],
      '}',
      '',
    ].join('\n');
  }
}
