import '../quote_shell_argument.dart';

class NpmCI {
  const NpmCI(this._run);

  final Future<void> Function(String command) _run;

  Future<void> ci({String? workspace}) => _run(
    workspace == null
        ? 'npm ci'
        : 'npm ci --workspace ${quoteShellArgument(workspace)}',
  );
}
