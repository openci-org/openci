import 'package:openci_workflow/openci_workflow.dart';

import '../../generated/paths.g.dart';

Future<void> main() async {
  final ci = await OpenCI.init(
    workflowName: 'ci: fork PR dashboard',
    machine: MachineType.linuxMedium,
    flutterVersion: FlutterVersion.v3_50_3,
    currentWorkingDirectory: WorkspacePaths.root.apps.dashboard,
    ciTriggers: [
      ForkCITrigger.pullRequest(
        branch: 'develop',
        triggerPaths: [
          'apps/dashboard/**',
          'packages/openci_shared/**',
          'packages/openci_integration_test/**',
          'packages/openci_workflow/**',
          'openci/apps/dashboard/fork_ci.dart',
          'openci/generated/paths.g.dart',
          'analysis_options.yaml',
          '.gitignore',
          '**/pubspec.yaml',
          'pubspec.lock',
          '.fvmrc',
          '.fvm/fvm_config.json',
        ],
      ),
    ],
  );

  await ci.dart.checkFormat();
  await ci.run(
    'cp test/firebase/fork_options.dart lib/firebase_options.dart',
  );
  await ci.dart.analyze(fatalInfos: true);
  await ci.flutter.unitTests(noPub: true, excludeTags: 'golden');
}
