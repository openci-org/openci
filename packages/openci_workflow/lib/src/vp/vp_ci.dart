import '../quote_shell_argument.dart';

class VpCI {
  const VpCI(this._run);

  final Future<void> Function(String command) _run;

  /// Checks formatting with the installed Vite+ CLI without rewriting files.
  Future<void> fmtCheck({
    String? workspace,
    List<String> paths = const [],
  }) => _run(
    [
      'npm exec --no',
      if (workspace != null) '--workspace ${quoteShellArgument(workspace)}',
      '-- vp fmt --check',
      if (paths.isNotEmpty) '--',
      ...paths.map(quoteShellArgument),
    ].join(' '),
  );
}
