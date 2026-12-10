import 'package:openci_workflow/openci_workflow.dart';

import '../generated/paths.g.dart';

Future<void> main() async {
  final openCI = await OpenCI.init(
    workflowName: 'OpenCI Workflow CI',
    cancelPreviousRuns: true,
    ciTriggers: [
      CITrigger.pullRequest(
        branch: '*',
        triggerPaths: [
          'packages/openci_workflow/**',
          'analysis_options.yaml',
          'openci/sdk/workflow_ci.dart',
          'openci/generated/**',
          '**/pubspec.yaml',
          'pubspec.lock',
          '.fvmrc',
        ],
      ),
      CITrigger.push(
        branch: 'develop',
        triggerPaths: [
          'packages/openci_workflow/**',
          'analysis_options.yaml',
          'openci/sdk/workflow_ci.dart',
          'openci/generated/**',
          '**/pubspec.yaml',
          'pubspec.lock',
          '.fvmrc',
        ],
      ),
    ],
    currentWorkingDirectory: WorkspacePaths.root.packages.openciWorkflow,
  );

  await openCI.dart.analyze(fatalInfos: true);
  await openCI.dart.test();
  await openCI.dart.test(paths: ['integration_test/virtual_ble_test.dart']);
}
