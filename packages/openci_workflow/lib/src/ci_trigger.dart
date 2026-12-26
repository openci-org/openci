import 'package:freezed_annotation/freezed_annotation.dart';

part 'ci_trigger.freezed.dart';

@Freezed(map: FreezedMapOptions.none, when: FreezedWhenOptions.none)
abstract class CITrigger with _$CITrigger {
  const CITrigger._();

  /// The branch filter for push and pull request triggers; null for releases.
  String? get branch => null;

  /// Run a push or pull request trigger when any changed file matches one of
  /// these repository-relative patterns.
  List<String>? get triggerPaths => null;

  /// Repository-relative patterns to ignore on push and pull request triggers.
  ///
  /// The trigger runs when at least one changed file matches none of these
  /// patterns. Choose either [triggerPaths] or [pathsIgnore] for a trigger.
  List<String>? get pathsIgnore => null;

  const factory CITrigger.push({
    required String branch,
    List<String>? triggerPaths,
    List<String>? pathsIgnore,
  }) = _PushCITrigger;

  const factory CITrigger.pullRequest({
    required String branch,
    List<String>? triggerPaths,
    List<String>? pathsIgnore,
  }) = _PullRequestCITrigger;

  /// Run when a GitHub Release is published, including pre-releases.
  ///
  /// [tag] matches the release's tag name, without `refs/tags/`. `*` matches
  /// any tag. Drafts, edits, and tag pushes do not start this trigger.
  const factory CITrigger.release({@Default('*') String tag}) =
      _ReleaseCITrigger;
}
