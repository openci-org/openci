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
if ! command -v go >/dev/null; then
  tools=$(mktemp -d)
  trap 'rm -r "$tools"' EXIT
  curl -fsSL https://go.dev/dl/go1.27.3.linux-amd64.tar.gz -o "$tools/go.tar.gz"
  echo "65efbc80fdc1fa2cd2631cad5b481777a68e8725f34e89f50fc6ac714e379b40  $tools/go.tar.gz" | sha256sum -c -
  tar -C "$tools" -xzf "$tools/go.tar.gz"
  export PATH="$tools/go/bin:$PATH"
fi

go version
unformatted=$(gofmt -l .)
if [ -n "$unformatted" ]; then
  echo "Run gofmt on these files:"
  echo "$unformatted"
  exit 1
fi
go vet ./...
go test -v ./...
''');
}
