import 'package:openci_workflow/openci_workflow.dart';

Future<void> main() async {
  final ci = await OpenCI.init(
    workflowName: 'ci: genuineci-server',
    machine: MachineType.linuxMedium,
    flutterVersion: FlutterVersion.v3_50_3,
    currentWorkingDirectory: 'apps/genuineci-server',
    cancelPreviousRuns: true,
    ciTriggers: [
      CITrigger.pullRequest(
        branch: '*',
        triggerPaths: [
          'apps/genuineci-server/**',
          'openci/apps/genuineci-server/ci.dart',
        ],
      ),
    ],
  );

  await ci.run(r'''
set -eu
export PATH="${CARGO_HOME:-$HOME/.cargo}/bin:$PATH"
if ! command -v rustup >/dev/null; then
  curl -fsSL https://sh.rustup.rs | sh -s -- -y --no-modify-path --profile minimal --component rustfmt,clippy
else
  rustup component add rustfmt clippy
fi

cargo fmt --check
cargo clippy --locked --all-targets -- -D warnings
cargo test --locked
''');
}
