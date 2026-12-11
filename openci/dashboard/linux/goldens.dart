import 'package:openci_workflow/openci_workflow.dart';

import '../../generated/paths.g.dart';

Future<void> main() async {
  final ci = await OpenCI.init(
    workflowName: 'Dashboard Linux Goldens',
    machine: MachineType.linuxMedium,
    flutterVersion: FlutterVersion.v3_50_3,
    currentWorkingDirectory: WorkspacePaths.root.apps.dashboard,
    cancelPreviousRuns: true,
    ciTriggers: [
      CITrigger.pullRequest(
        branch: '*',
        triggerPaths: [
          'apps/dashboard/**',
          'apps/website/src/assets/fonts/**',
          'packages/openci_shared/**',
          'openci/dashboard/linux/goldens.dart',
          'pubspec.yaml',
          'pubspec.lock',
          '.fvmrc',
        ],
      ),
    ],
  );
  await ci.run('dart run tool/openci_goldens.dart');
}
