import 'ci_trigger.dart';
import 'ci_trigger_type.dart';

final class ForkCITrigger implements CITrigger {
  const ForkCITrigger.pullRequest({
    this.branch = '*',
    this.triggerPaths,
    this.pathsIgnore,
  });

  @override
  CITriggerType get type => CITriggerType.forkPullRequest;

  @override
  String? get tag => null;

  @override
  final String branch;

  @override
  final List<String>? triggerPaths;

  @override
  final List<String>? pathsIgnore;
}
