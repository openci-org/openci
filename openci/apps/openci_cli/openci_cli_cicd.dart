import 'package:openci_workflow/openci_workflow.dart';

import '../../generated/paths.g.dart';
import '../../generated/secrets.g.dart';

Future<void> main() async {
  final ci = await OpenCI.init(
    workflowName: 'ci/cd: openci_cli',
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
          'openci/apps/openci_cli/openci_cli_cicd.dart',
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
          'openci/apps/openci_cli/openci_cli_cicd.dart',
          'openci/generated/paths.g.dart',
          '.gitignore',
          '**/pubspec.yaml',
          'pubspec.lock',
          '.fvmrc',
          '.fvm/fvm_config.json',
        ],
      ),
      CITrigger.release(),
    ],
    currentWorkingDirectory: WorkspacePaths.root.apps.openciCli,
  );

  await ci.dart.checkFormat();
  await ci.dart.analyze(fatalInfos: true);
  await ci.dart.test();

  if (ci.context is ReleaseContext) {
    await ci.pubDev.publish(
      serviceAccountJsonBase64: Secrets.pubDevServiceAccountJsonBase64.value,
      skipIfPublished: true,
    );
    return;
  }

  await ci.pubDev.dryRun();
}
