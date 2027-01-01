import 'package:openci_workflow/openci_workflow.dart';

Future<void> main() async {
  final ci = await OpenCI.init(
    workflowName: 'ci: Supabase RLS',
    flutterVersion: FlutterVersion.v3_50_3,
    machine: MachineType.linuxMedium,
    cancelPreviousRuns: true,
    ciTriggers: const [
      CITrigger.pullRequest(
        branch: '*',
        triggerPaths: [
          'supabase/migrations/**',
          'supabase/test/rls/**',
          'supabase/tool/migration/**',
          'supabase/test/migration/**',
          'supabase/pubspec.yaml',
          'pubspec.yaml',
          'pubspec.lock',
          'supabase/config.toml',
          'openci/supabase/rls.dart',
        ],
      ),
    ],
  );

  const tools = 'npm exec --yes --package=supabase@3.8.0 --';
  const supabase = '$tools supabase';

  await ci.run('dart pub get --enforce-lockfile', workingDirectory: 'supabase');
  await ci.run(
    'dart format --output=none --set-exit-if-changed test/rls tool/migration test/migration',
    workingDirectory: 'supabase',
  );
  await ci.run(
    'dart analyze test/rls tool/migration test/migration',
    workingDirectory: 'supabase',
  );
  await ci.run('docker info >/dev/null');

  // ci.run exits on failure, so keep the cleanup trap in the test process.
  await ci.run('''
set -e
if ! $supabase status >/dev/null 2>&1; then
  trap '$supabase stop' EXIT
  $supabase start -x studio,postgres-meta,logflare,vector,mailpit,imgproxy,realtime,edge-runtime,storage-api,supavisor >/dev/null
fi
(cd supabase && $tools dart test test/rls test/migration)
''');
}
