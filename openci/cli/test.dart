import 'package:openci_workflow/openci_workflow.dart';

import '../generated/paths.g.dart';

Future<void> main() async {
  const triggerPaths = [
    'apps/openci_cli/**',
    'packages/openci_shared/**',
    'packages/openci_workflow/**',
    'openci/cli/test.dart',
    'openci/generated/paths.g.dart',
    '**/pubspec.yaml',
    'pubspec.lock',
    '.fvmrc',
  ];

  final ci = await OpenCI.init(
    workflowName: 'ci: openci_cli',
    machine: MachineType.linuxMedium,
    cancelPreviousRuns: true,
    ciTriggers: [
      CITrigger.pullRequest(branch: '*', triggerPaths: triggerPaths),
      CITrigger.push(branch: 'develop', triggerPaths: triggerPaths),
    ],
    currentWorkingDirectory: WorkspacePaths.root.apps.openciCli,
  );

  await ci.dart.test();
  await ci.run('dart pub publish --dry-run');
}
