import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:glob/glob.dart';
import 'package:openci_workflow/openci_workflow.dart'
    show CITriggerType, FlutterVersion, MachineType, OpenCI;
import 'package:path/path.dart' as p;

part 'open_ci_parser.freezed.dart';

// Directory segments follow the same portable path grammar as the executor.
final _workflowFile = RegExp(r'^(?:[A-Za-z0-9_-]+/)*[A-Za-z0-9_.-]+\.dart$');
const _supportDirectories = {'generated', 'lib', 'test', 'tool'};

bool isWorkflowSourcePath(String path) =>
    _workflowFile.hasMatch(path) &&
    !_supportDirectories.contains(path.split('/').first);

enum TriggerMatch { none, run, skipped }

/// Run a matching workflow if a complete diff is unavailable.
TriggerMatch matchWorkflow(
  ParsedWorkflow workflow, {
  required String eventType,
  required String branch,
  required List<String>? changedFiles,
}) {
  final triggers = workflow.ciTriggers
      .where((trigger) => trigger.matches(eventType: eventType, branch: branch))
      .toList();
  if (triggers.isEmpty) return TriggerMatch.none;
  if (triggers.any((trigger) => !trigger.hasPathFilter)) {
    return TriggerMatch.run;
  }
  if (changedFiles == null) return TriggerMatch.run;
  return triggers.any((trigger) => trigger.matchesChangedFiles(changedFiles))
      ? TriggerMatch.run
      : TriggerMatch.skipped;
}

class WorkflowConfigurationException extends FormatException {
  const WorkflowConfigurationException(super.message);
}

@freezed
abstract class ParsedWorkflow with _$ParsedWorkflow {
  const ParsedWorkflow._();

  const factory ParsedWorkflow({
    required String workflowFileName,
    required String workflowName,
    required List<ParsedCITrigger> ciTriggers,
    @Default(MachineType.macOsLatest) MachineType machine,
    @Default(OpenCI.defaultCancelPreviousRuns) bool cancelPreviousRuns,
    String? flutterVersion,
  }) = _ParsedWorkflow;

  bool matches({required String eventType, required String branch}) =>
      ciTriggers.any(
        (trigger) => trigger.matches(eventType: eventType, branch: branch),
      );
}

@freezed
abstract class ParsedCITrigger with _$ParsedCITrigger {
  const ParsedCITrigger._();

  const factory ParsedCITrigger({
    required String type,
    required String branch, // The tag pattern for release triggers.
    List<String>? triggerPaths,
    List<String>? pathsIgnore,
  }) = _ParsedCITrigger;

  bool matches({
    required String eventType, // GitHub spells pullRequest as pull_request.
    required String branch,
  }) {
    final expectedEventType = switch (type) {
      'push' => 'push',
      'pullRequest' => 'pull_request',
      'forkPullRequest' => 'fork_pull_request',
      'release' => 'release',
      _ => null,
    };

    if (eventType != expectedEventType) {
      return false;
    }

    return _matchesBranch(this.branch, branch);
  }

  bool get hasPathFilter => triggerPaths != null || pathsIgnore != null;

  /// An omitted path filter accepts every change, including an empty diff.
  bool matchesChangedFiles(List<String> changedPaths) {
    final patterns = triggerPaths ?? pathsIgnore;
    if (patterns == null) return true;

    final globs = patterns.map(
      (pattern) => Glob(pattern, context: p.posix, caseSensitive: true),
    );
    if (triggerPaths != null) {
      return globs.any((glob) => changedPaths.any(glob.matches));
    }
    final ignored = globs.toList();
    return changedPaths.any(
      (path) => !ignored.any((glob) => glob.matches(path)),
    );
  }

  static bool _matchesBranch(String pattern, String branch) {
    if (pattern == '*' || pattern == branch) {
      return true;
    }

    if (pattern.contains('*')) {
      final regexPattern =
          '^${RegExp.escape(pattern).replaceAll(r'\*', '.*')}\$';
      return RegExp(regexPattern).hasMatch(branch);
    }

    return false;
  }
}

ParsedWorkflow? parseOpenCIWorkflow(String source, String fileName) {
  try {
    final parseResult = parseString(content: source, throwIfDiagnostics: false);
    final visitor = _OpenCIInitVisitor(fileName);
    parseResult.unit.accept(visitor);
    return visitor.workflow;
  } on WorkflowConfigurationException {
    rethrow;
  } catch (_) {
    return null;
  }
}

class _OpenCIInitVisitor extends RecursiveAstVisitor<void> {
  _OpenCIInitVisitor(this.fileName);

  final String fileName;
  ParsedWorkflow? workflow;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    super.visitMethodInvocation(node);

    final target = node.target;
    final methodName = node.methodName.name;

    if (target is SimpleIdentifier &&
        target.name == 'OpenCI' &&
        methodName == 'init') {
      _extractFromInitArgs(node.argumentList);
    }
  }

  void _extractFromInitArgs(ArgumentList argumentList) {
    String? workflowName;
    List<ParsedCITrigger>? ciTriggers;
    var machine = MachineType.macOsLatest;
    var cancelPreviousRuns = OpenCI.defaultCancelPreviousRuns;
    String? flutterVersion;

    for (final argument in argumentList.arguments) {
      if (argument is NamedArgument) {
        final paramName = argument.name.lexeme;
        final expression = argument.argumentExpression;

        if (paramName == 'workflowName') {
          workflowName = _extractStringValue(expression);
        } else if (paramName == 'ciTriggers') {
          ciTriggers = _extractTriggers(expression);
        } else if (paramName == 'machine') {
          machine = _extractMachine(expression);
        } else if (paramName == 'cancelPreviousRuns') {
          if (expression is! BooleanLiteral) {
            throw WorkflowConfigurationException(
              '$fileName: cancelPreviousRuns must be a literal boolean',
            );
          }
          cancelPreviousRuns = expression.value;
        } else if (paramName == 'flutterVersion' &&
            expression is! NullLiteral) {
          flutterVersion = _extractFlutterVersion(expression);
          if (flutterVersion == null ||
              !RegExp(
                r'^\d+\.\d+\.\d+(?:-[0-9A-Za-z]+(?:[.-][0-9A-Za-z]+)*)?$',
              ).hasMatch(flutterVersion)) {
            throw WorkflowConfigurationException(
              '$fileName: flutterVersion must be a FlutterVersion preset '
              'such as FlutterVersion.v3_47_8',
            );
          }
        }
      }
    }

    if (workflowName != null && ciTriggers != null) {
      workflow = ParsedWorkflow(
        workflowFileName: fileName,
        workflowName: workflowName,
        ciTriggers: ciTriggers,
        machine: machine,
        cancelPreviousRuns: cancelPreviousRuns,
        flutterVersion: flutterVersion,
      );
    }
  }

  bool _isMachineReference(Expression? expression) =>
      switch (expression?.unParenthesized) {
        SimpleIdentifier(name: 'MachineType') ||
        PrefixedIdentifier(prefix: SimpleIdentifier(name: 'MachineType')) ||
        PrefixedIdentifier(identifier: SimpleIdentifier(name: 'MachineType')) ||
        DotShorthandPropertyAccess() => true,
        PropertyAccess(:final target) => _isMachineReference(target),
        _ => false,
      };

  MachineType _extractMachine(Expression expression) {
    final value = expression.unParenthesized;
    final callsPreset = switch (value) {
      DotShorthandInvocation() || InstanceCreationExpression() => true,
      MethodInvocation(:final target) => _isMachineReference(target),
      InvocationExpression(:final function) => _isMachineReference(function),
      _ => false,
    };
    if (callsPreset) {
      throw WorkflowConfigurationException(
        '$fileName: machine must be a MachineType enum literal',
      );
    }
    final name = _enumLiteralName(value, 'MachineType');
    // Existing workflows can select macOS through a variable the planner cannot resolve.
    if (name == null) return MachineType.macOsLatest;
    return MachineType.values.asNameMap()[name] ??
        (throw WorkflowConfigurationException(
          '$fileName: unknown MachineType.$name',
        ));
  }

  String? _extractFlutterVersion(Expression expression) {
    final value = expression.unParenthesized;
    // Older workflow SDKs accept release strings and FlutterVersion.*.value.
    final preset = switch (value) {
      PropertyAccess(
        isNullAware: false,
        target: final PrefixedIdentifier target,
        propertyName: SimpleIdentifier(name: 'value'),
      ) =>
        target,
      _ => value,
    };
    final name = _enumLiteralName(preset, 'FlutterVersion');
    return FlutterVersion.values.asNameMap()[name]?.value ??
        _extractStringValue(value);
  }

  String? _enumLiteralName(Expression value, String typeName) =>
      switch (value) {
        PrefixedIdentifier(:final prefix, :final identifier)
            when prefix.name == typeName =>
          identifier.name,
        PropertyAccess(
          isNullAware: false,
          target: PrefixedIdentifier(:final identifier),
          :final propertyName,
        )
            when identifier.name == typeName =>
          propertyName.name,
        DotShorthandPropertyAccess(:final propertyName) => propertyName.name,
        _ => null,
      };

  List<ParsedCITrigger>? _extractTriggers(Expression expression) {
    if (expression is! ListLiteral) return null;

    final triggers = <ParsedCITrigger>[];
    for (final element in expression.elements) {
      if (element is! Expression) return null;
      final trigger = _extractTrigger(element);
      if (trigger == null) return null;
      triggers.add(trigger);
    }
    final forkType = CITriggerType.forkPullRequest.name;
    if (triggers.any((t) => t.type == forkType) &&
        triggers.any((t) => t.type != forkType)) {
      throw WorkflowConfigurationException(
        '$fileName: ForkCITrigger.pullRequest requires a separate workflow',
      );
    }
    return triggers;
  }

  ParsedCITrigger? _extractTrigger(Expression expression) {
    String? className;
    String? triggerType;
    ArgumentList? argumentList;

    if (expression is MethodInvocation) {
      final target = expression.target;
      if (target is SimpleIdentifier) {
        className = target.name;
      } else if (target is PrefixedIdentifier) {
        className = target.identifier.name;
      }
      triggerType = expression.methodName.name;
      argumentList = expression.argumentList;
    } else if (expression is InstanceCreationExpression) {
      final constructor = expression.constructorName;
      if (constructor.name != null) {
        className = constructor.type.name.lexeme;
        triggerType = constructor.name!.name;
      } else {
        // Before resolution, `const CITrigger.push(...)` is a prefixed type.
        className = constructor.type.importPrefix?.name.lexeme;
        triggerType = constructor.type.name.lexeme;
      }
      argumentList = expression.argumentList;
    }

    final type = switch ((className, triggerType)) {
      ('CITrigger', 'push') => CITriggerType.push,
      ('CITrigger', 'pullRequest') => CITriggerType.pullRequest,
      ('CITrigger', 'release') => CITriggerType.release,
      ('ForkCITrigger', 'pullRequest') => CITriggerType.forkPullRequest,
      _ => null,
    };
    if (type == null || argumentList == null) return null;

    if (type == CITriggerType.release) {
      var tag = '*';
      for (final argument in argumentList.arguments) {
        if (argument is! NamedArgument || argument.name.lexeme != 'tag') {
          throw WorkflowConfigurationException(
            '$fileName: CITrigger.release only accepts a tag filter',
          );
        }
        final value = _extractStringValue(argument.argumentExpression);
        if (value == null || value.trim().isEmpty || value.trim() != value) {
          throw WorkflowConfigurationException(
            '$fileName: CITrigger.release.tag must be a nonempty literal string',
          );
        }
        tag = value;
      }
      return ParsedCITrigger(type: type.name, branch: tag);
    }

    final isFork = type == CITriggerType.forkPullRequest;
    final constructor = '$className.$triggerType';
    final remainingFilters = isFork
        ? {'branch', 'triggerPaths', 'pathsIgnore'}
        : null;
    String? branch = isFork ? '*' : null;
    List<String>? triggerPaths;
    String? triggerPathsArgument;
    List<String>? pathsIgnore;
    for (final argument in argumentList.arguments) {
      if (remainingFilters != null &&
          (argument is! NamedArgument ||
              !remainingFilters.remove(argument.name.lexeme))) {
        throw WorkflowConfigurationException(
          '$fileName: $constructor expects unique named filters: branch, triggerPaths, pathsIgnore',
        );
      }
      if (argument is! NamedArgument) continue;
      final name = argument.name.lexeme;
      switch (name) {
        case 'branch':
          branch = _extractStringValue(argument.argumentExpression);
          if (isFork &&
              (branch == null || branch.isEmpty || branch.trim() != branch)) {
            throw WorkflowConfigurationException(
              '$fileName: $constructor.branch must be a nonempty literal string',
            );
          }
        // Older workflow SDKs call the inclusion filter 'paths'.
        case 'triggerPaths' || 'paths':
          if (triggerPathsArgument != null) {
            throw WorkflowConfigurationException(
              '$fileName: $constructor has multiple inclusion filters: '
              '$triggerPathsArgument, $name',
            );
          }
          triggerPathsArgument = name;
          triggerPaths = _extractPaths(
            argument.argumentExpression,
            '$constructor.$name',
          );
        case 'pathsIgnore':
          pathsIgnore = _extractPaths(
            argument.argumentExpression,
            '$constructor.pathsIgnore',
          );
      }
    }
    if (triggerPaths != null && pathsIgnore != null) {
      throw WorkflowConfigurationException(
        '$fileName: $constructor accepts either $triggerPathsArgument or pathsIgnore',
      );
    }
    if (branch == null) return null;
    return ParsedCITrigger(
      type: type.name,
      branch: branch,
      triggerPaths: triggerPaths,
      pathsIgnore: pathsIgnore,
    );
  }

  List<String>? _extractPaths(Expression expression, String triggerFilter) {
    Never invalid(String reason) => throw WorkflowConfigurationException(
      '$fileName: $triggerFilter $reason',
    );

    if (expression is NullLiteral) return null;
    if (expression is! ListLiteral || expression.elements.isEmpty) {
      invalid('must be a non-empty literal list of strings');
    }

    final patterns = <String>[];
    for (final element in expression.elements) {
      if (element is! Expression) {
        invalid('must contain only literal strings');
      }
      final pattern = _extractStringValue(element);
      if (pattern == null) {
        invalid('must contain only literal strings');
      }
      if (pattern.trim().isEmpty ||
          pattern.startsWith('!') ||
          p.posix.isAbsolute(pattern) ||
          // Drive and UNC roots are invalid; leading glob escapes are allowed.
          p.windows.rootPrefix(pattern).length > 1 ||
          p.posix.split(pattern).contains('..')) {
        invalid('contains an invalid repository-relative pattern: "$pattern"');
      }
      try {
        Glob(pattern, context: p.posix, caseSensitive: true);
      } on FormatException catch (error) {
        invalid('contains an invalid glob "$pattern": ${error.message}');
      }
      patterns.add(pattern);
    }
    return List.unmodifiable(patterns);
  }

  String? _extractStringValue(Expression expression) {
    if (expression is SimpleStringLiteral) {
      return expression.value;
    } else if (expression is StringInterpolation) {
      final buffer = StringBuffer();
      for (final element in expression.elements) {
        if (element is InterpolationString) {
          buffer.write(element.value);
        } else {
          return null;
        }
      }
      return buffer.toString();
    }
    return null;
  }
}
