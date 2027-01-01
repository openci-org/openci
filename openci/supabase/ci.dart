import 'package:openci_workflow/openci_workflow.dart';

Future<void> main() async {
  final ci = await OpenCI.init(
    workflowName: 'ci: Supabase Edge Functions',
    flutterVersion: FlutterVersion.v3_50_3,
    machine: MachineType.linuxMedium,
    cancelPreviousRuns: true,
    ciTriggers: const [
      CITrigger.pullRequest(
        branch: '*',
        triggerPaths: [
          'supabase/functions/**',
          'supabase/runtime/**',
          'supabase/tool/host.dart',
          'supabase/tool/host/**',
          'supabase/test/host/**',
          'supabase/migrations/**',
          'supabase/test/functions/**',
          'supabase/test/rls/team_fixture.dart',
          'supabase/test/rls/local_supabase.dart',
          'supabase/pubspec.yaml',
          'pubspec.yaml',
          'pubspec.lock',
          'supabase/config.toml',
          'supabase/deno.json',
          'supabase/deno.lock',
          'openci/supabase/ci.dart',
        ],
      ),
    ],
  );

  const deno = 'npm exec --yes --package=deno@2.9.10 -- deno';
  const tools = 'npm exec --yes --package=supabase@3.8.0 --';
  const supabase = '$tools supabase';

  await ci.run('$deno fmt --check', workingDirectory: 'supabase');
  await ci.run('$deno lint', workingDirectory: 'supabase');
  await ci.run('$deno check functions runtime', workingDirectory: 'supabase');
  await ci.run('dart pub get --enforce-lockfile', workingDirectory: 'supabase');
  await ci.run(
    'dart format --output=none --set-exit-if-changed test/functions tool/host.dart tool/host test/host',
    workingDirectory: 'supabase',
  );
  await ci.run(
    'dart analyze test/functions tool/host.dart tool/host test/host',
    workingDirectory: 'supabase',
  );
  await ci.run('docker info >/dev/null');

  // ci.run exits on failure, so keep the cleanup trap in the test process.
  await ci.run('''
set -e
if ! $supabase status >/dev/null 2>&1; then
  trap '$supabase stop' EXIT
  $supabase start -x studio,postgres-meta,logflare,vector,mailpit,imgproxy,realtime,storage-api,supavisor >/dev/null
fi
(cd supabase && $tools dart test test/functions test/host)
export SUPABASE_DB_URL=\$($supabase status -o json | node -p "JSON.parse(require('fs').readFileSync(0)).DB_URL")
(cd supabase && $deno test --allow-env --allow-net=127.0.0.1 test/functions)
''');
}
