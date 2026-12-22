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
          'analysis_options.yaml',
          'packages/openci_shared/**',
          'packages/openci_workflow/**',
          'openci/apps/openci_cli/test.dart',
          'openci/generated/paths.g.dart',
          '.gitignore',
          '**/pubspec.yaml',
          'pubspec.lock',
          '.fvmrc',
          '.fvm/fvm_config.json',
        ],
      ),
      CITrigger.push(
        branch: 'develop',
        triggerPaths: [
          'apps/openci_cli/**',
          'analysis_options.yaml',
          'packages/openci_shared/**',
          'packages/openci_workflow/**',
          'openci/apps/openci_cli/test.dart',
          'openci/generated/paths.g.dart',
          '.gitignore',
          '**/pubspec.yaml',
          'pubspec.lock',
          '.fvmrc',
          '.fvm/fvm_config.json',
        ],
      ),
    ],
    currentWorkingDirectory: WorkspacePaths.root.apps.openciCli,
  );

  await ci.dart.checkFormat();
  await ci.dart.analyze(fatalInfos: true);
  await ci.dart.test();
  await ci.pubDev.dryRun();
}
