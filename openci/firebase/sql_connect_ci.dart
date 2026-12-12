import 'package:openci_workflow/openci_workflow.dart';

Future<void> main() async {
  final ci = await OpenCI.init(
    workflowName: 'SQL Connect CI',
    machine: MachineType.linuxMedium,
    flutterVersion: FlutterVersion.v3_50_3,
    cancelPreviousRuns: true,
    ciTriggers: [
      CITrigger.pullRequest(
        branch: '*',
        triggerPaths: [
          'openci/**',
          'firebase/{dataconnect,functions,generated,dart_functions}/**',
          'firebase/scripts/{test-dataconnect,deploy-functions}.mjs',
          'firebase/{package.json,tsconfig*.json,healthcheck.ts}',
          'packages/{openci_workflow,openci_shared}/**',
          '**/pubspec.yaml',
          'pubspec.lock',
          'package.json',
          'package-lock.json',
          '.node-version',
          '.fvmrc',
        ],
      ),
    ],
  );

  const node = 'bash openci/tool/with_node.sh';
  await ci.run('$node npm ci --workspace firebase --include-workspace-root');
  await ci.run('$node npm run build --workspace firebase');
  await ci.run('$node node firebase/scripts/test-dataconnect.mjs');
}
