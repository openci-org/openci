import 'ci_trigger_type.dart';

class CITrigger {
  const CITrigger.push({
    required String this.branch,
    this.triggerPaths,
    this.pathsIgnore,
  }) : type = CITriggerType.push,
       tag = null;

  const CITrigger.pullRequest({
    required String this.branch,
    this.triggerPaths,
    this.pathsIgnore,
  }) : type = CITriggerType.pullRequest,
       tag = null;

  const CITrigger.release({String this.tag = '*'})
    : type = CITriggerType.release,
      branch = null,
      triggerPaths = null,
      pathsIgnore = null;

  final CITriggerType type;
  final String? tag;
  final String? branch;
  final List<String>? triggerPaths;
  final List<String>? pathsIgnore;
}
