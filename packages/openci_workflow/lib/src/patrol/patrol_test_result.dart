part of 'patrol_ci.dart';

class PatrolTestResult {
  PatrolTestResult(List<String> urls) : previewUrls = List.unmodifiable(urls);

  final List<String> previewUrls;
  String? get previewUrl => previewUrls.firstOrNull;
}

class PatrolTestFailure extends ProcessException {
  PatrolTestFailure(ProcessException cause, this.result)
    : super(cause.executable, cause.arguments, cause.message, cause.errorCode);

  final PatrolTestResult result;
}
