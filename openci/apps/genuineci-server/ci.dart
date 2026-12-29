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
go_version=go1.27.5
unset GOROOT
export GOTOOLCHAIN=local
if ! command -v go >/dev/null || [ "$(go env GOVERSION)" != "$go_version" ]; then
  tools=$(mktemp -d)
  trap 'rm -r "$tools"' EXIT
  curl -fsSL "https://go.dev/dl/$go_version.linux-amd64.tar.gz" -o "$tools/go.tar.gz"
  echo "174b28eaedab04ef98bf14ee72d24122d14f66fcde618c76028b61d9f88fff91  $tools/go.tar.gz" | sha256sum -c -
  tar -C "$tools" -xzf "$tools/go.tar.gz"
  export PATH="$tools/go/bin:$PATH"
fi

go version
unformatted=$("$(go env GOROOT)/bin/gofmt" -l .)
if [ -n "$unformatted" ]; then
  echo "Run gofmt on these files:"
  echo "$unformatted"
  exit 1
fi
go vet ./...
go test -v ./...
''');
}
