import 'package:openci_workflow/openci_workflow.dart';

import '../generated/paths.g.dart';

Future<void> main() async {
  final ci = await OpenCI.init(
    workflowName: 'OpenCI Integration Test CI',
    flutterVersion: FlutterVersion.v3_50_3,
    machine: MachineType.linuxMedium,
    cancelPreviousRuns: true,
    ciTriggers: [
      CITrigger.pullRequest(
        branch: '*',
        triggerPaths: [
          'packages/openci_integration_test/**',
          'analysis_options.yaml',
          'openci/sdk/integration_test_ci.dart',
          'openci/sdk/integration_test_cd.dart',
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
          'packages/openci_integration_test/**',
          'analysis_options.yaml',
          'openci/sdk/integration_test_ci.dart',
          'openci/sdk/integration_test_cd.dart',
          'packages/openci_workflow/**',
          'openci/generated/**',
          '**/pubspec.yaml',
          'pubspec.lock',
          '.fvmrc',
        ],
      ),
    ],
    currentWorkingDirectory: WorkspacePaths.root.packages.openciIntegrationTest,
  );

  await ci.dart.analyze(fatalInfos: true);
  await ci.flutter.unitTests();
  await ci.pubDev.dryRun();
}
