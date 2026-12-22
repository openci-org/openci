import 'package:openci_workflow/openci_workflow.dart';

import '../generated/paths.g.dart';

Future<void> main() async {
  final ci = await OpenCI.init(
    workflowName: 'Workflow Scripts CI',
    machine: MachineType.linuxMedium,
    flutterVersion: FlutterVersion.v3_50_3,
    cancelPreviousRuns: true,
    ciTriggers: [
      CITrigger.pullRequest(
        branch: '*',
        triggerPaths: [
          'openci/**',
          'packages/openci_workflow/**',
          'analysis_options.yaml',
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
          'openci/**',
          'packages/openci_workflow/**',
          'analysis_options.yaml',
          '.gitignore',
          '**/pubspec.yaml',
          'pubspec.lock',
          '.fvmrc',
          '.fvm/fvm_config.json',
        ],
      ),
    ],
    currentWorkingDirectory: WorkspacePaths.root.openci,
  );

  await ci.dart.checkFormat();
  await ci.dart.analyze(fatalInfos: true);
  await ci.dart.test();
}
