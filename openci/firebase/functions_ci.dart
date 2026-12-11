import 'package:openci_workflow/openci_workflow.dart';

Future<void> main() async {
  final openCI = await OpenCI.init(
    workflowName: 'Firebase Functions CI',
    flutterVersion: FlutterVersion.v3_50_3,
    machine: MachineType.linuxMedium,
    cancelPreviousRuns: true,
    ciTriggers: [
      CITrigger.pullRequest(
        branch: '*',
        triggerPaths: [
          'firebase/{functions,generated,scripts}/**',
          'firebase/{healthcheck.ts,package.json,tsconfig*.json}',
          'package.json',
          'package-lock.json',
          'vite.config.mts',
          '.node-version',
          'openci/firebase/functions_ci.dart',
          'openci/tool/with_node.sh',
          'packages/openci_workflow/**',
          'openci/generated/**',
          '**/pubspec.yaml',
          'pubspec.lock',
          '.fvmrc',
        ],
      ),
      CITrigger.push(
        branch: 'develop',
        triggerPaths: [
          'firebase/{functions,generated,scripts}/**',
          'firebase/{healthcheck.ts,package.json,tsconfig*.json}',
          'package.json',
          'package-lock.json',
          'vite.config.mts',
          '.node-version',
          'openci/firebase/functions_ci.dart',
          'openci/tool/with_node.sh',
          'packages/openci_workflow/**',
          'openci/generated/**',
          '**/pubspec.yaml',
          'pubspec.lock',
          '.fvmrc',
        ],
      ),
    ],
  );

  await openCI.run('bash firebase/scripts/ci.sh');
}
