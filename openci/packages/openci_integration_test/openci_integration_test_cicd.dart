import 'package:openci_workflow/openci_workflow.dart';

import '../../generated/paths.g.dart';
import '../../generated/secrets.g.dart';

Future<void> main() async {
  final ci = await OpenCI.init(
    workflowName: 'ci/cd: openci_integration_test package',
    flutterVersion: FlutterVersion.v3_50_3,
    machine: MachineType.linuxMedium,
    cancelPreviousRuns: true,
    ciTriggers: [
      CITrigger.pullRequest(
        branch: '*',
        triggerPaths: [
          'packages/openci_integration_test/**',
          'analysis_options.yaml',
          'openci/packages/openci_integration_test/**',
          'packages/openci_workflow/**',
          'openci/generated/**',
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
          'packages/openci_integration_test/**',
          'analysis_options.yaml',
          'openci/packages/openci_integration_test/**',
          'packages/openci_workflow/**',
          'openci/generated/**',
          '.gitignore',
          '**/pubspec.yaml',
          'pubspec.lock',
          '.fvmrc',
          '.fvm/fvm_config.json',
        ],
      ),
      CITrigger.release(),
    ],
    currentWorkingDirectory: WorkspacePaths.root.packages.openciIntegrationTest,
  );

  await ci.dart.checkFormat();
  await ci.dart.analyze(fatalInfos: true);
  await ci.flutter.unitTests();

  if (ci.context is ReleaseContext) {
    await ci.pubDev.publish(
      serviceAccountJsonBase64: Secrets.pubDevServiceAccountJsonBase64.value,
      skipIfPublished: true,
    );
    return;
  }

  await ci.pubDev.dryRun();
}
