import 'package:openci_workflow/openci_workflow.dart';

import '../../generated/paths.g.dart';

Future<void> main() async {
  final ci = await OpenCI.init(
    workflowName: 'ci: openci_cli',
    flutterVersion: FlutterVersion.v3_50_3,
    machine: MachineType.linuxMedium,
    cancelPreviousRuns: true,
    ciTriggers: [
      CITrigger.pullRequest(
        branch: '*',
        triggerPaths: [
          'apps/openci_cli/**',
          'packages/openci_shared/**',
          'packages/openci_workflow/**',
          'openci/apps/openci_cli/test.dart',
          'openci/generated/paths.g.dart',
          '**/pubspec.yaml',
          'pubspec.lock',
          '.fvmrc',
        ],
      ),
      CITrigger.push(
        branch: 'develop',
        triggerPaths: [
          'apps/openci_cli/**',
          'packages/openci_shared/**',
          'packages/openci_workflow/**',
          'openci/apps/openci_cli/test.dart',
          'openci/generated/paths.g.dart',
          '**/pubspec.yaml',
          'pubspec.lock',
          '.fvmrc',
        ],
      ),
    ],
    currentWorkingDirectory: WorkspacePaths.root.apps.openciCli,
  );

  await ci.dart.analyze();
  await ci.dart.test();
  await ci.pubDev.dryRun();
}
