import '../quote_shell_argument.dart';

class DartCI {
  const DartCI(this._run);

  final Future<void> Function(String command, {String? workingDirectory}) _run;

  /// Runs a single code generation build with the target package's build_runner.
  Future<void> runBuildRunner({String? dir}) =>
      _run('dart run build_runner build', workingDirectory: dir);

  Future<void> analyze({
    String? dir,
    bool fatalInfos = false,
    bool fatalWarnings = true,
  }) => _run(
    [
      'dart analyze',
      if (fatalInfos) '--fatal-infos',
      if (!fatalWarnings) '--no-fatal-warnings',
    ].join(' '),
    workingDirectory: dir,
  );

  /// Runs the default test suite, or the specified files and directories.
  Future<void> test({String? dir, List<String> paths = const []}) => _run(
    [
      'dart test',
      if (paths.isNotEmpty) '--',
      ...paths.map(quoteShellArgument),
    ].join(' '),
    workingDirectory: dir,
  );

  /// Checks tracked and non-ignored new Dart files without rewriting them.
  ///
  /// Uses the workflow's working directory unless [dir] overrides it. The
  /// directory must be inside a Git checkout. An empty file selection succeeds;
  /// formatting differences, Git errors, and formatter errors fail the command.
  Future<void> checkFormat({String? dir}) {
    const command =
        'git ls-files --cached --others --exclude-standard -z -- "*.dart" '
        '| xargs -0 -r dart format --output=none --set-exit-if-changed --';

    // Preserve Git failures even when xargs receives no files.
    return _run(
      'bash -o pipefail -c ${quoteShellArgument(command)}',
      workingDirectory: dir,
    );
  }
}
