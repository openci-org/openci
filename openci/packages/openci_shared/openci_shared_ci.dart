import 'package:openci_workflow/openci_workflow.dart';

import '../../generated/paths.g.dart';

Future<void> main() async {
  final openCI = await OpenCI.init(
    workflowName: 'ci: openci_shared package',
    flutterVersion: FlutterVersion.v3_50_3,
    machine: MachineType.linuxMedium,
    cancelPreviousRuns: true,
    ciTriggers: [
      CITrigger.pullRequest(
        branch: '*',
        triggerPaths: [
          'packages/openci_shared/**',
          'analysis_options.yaml',
          'openci/packages/openci_shared/**',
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
          'packages/openci_shared/**',
          'analysis_options.yaml',
          'openci/packages/openci_shared/**',
          'packages/openci_workflow/**',
          'openci/generated/**',
          '**/pubspec.yaml',
          'pubspec.lock',
          '.fvmrc',
        ],
      ),
    ],
    currentWorkingDirectory: WorkspacePaths.root.packages.openciShared,
  );

  await openCI.dart.analyze(fatalInfos: true);

  await openCI.dart.test();
}
