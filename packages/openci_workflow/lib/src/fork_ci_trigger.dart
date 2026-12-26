import 'ci_trigger.dart';

final class ForkCITrigger implements CITrigger {
  const ForkCITrigger.pullRequest({
    this.branch = '*',
    this.triggerPaths,
    this.pathsIgnore,
  });

  @override
  final String branch;

  @override
  final List<String>? triggerPaths;

  @override
  final List<String>? pathsIgnore;
}
