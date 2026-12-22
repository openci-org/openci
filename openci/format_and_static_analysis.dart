import 'package:openci_workflow/openci_workflow.dart';

import 'generated/paths.g.dart';
import 'generated/secrets.g.dart';

Future<void> main() async {
  final ci = await OpenCI.init(
    workflowName: 'Dart Format Check & Static Analysis',
    machine: MachineType.linuxMedium,
    flutterVersion: FlutterVersion.v3_50_3,
    ciTriggers: [
      CITrigger.pullRequest(
        branch: '*',
        triggerPaths: [
          '**/*.dart',
          'openci/**',
          'packages/openci_workflow/**',
          '**/analysis_options.yaml',
          '**/pubspec.yaml',
          '**/.gitignore',
          'pubspec.lock',
          '.fvmrc',
          '.fvm/fvm_config.json',
        ],
      ),
      CITrigger.push(
        branch: 'develop',
        triggerPaths: [
          '**/*.dart',
          'openci/**',
          'packages/openci_workflow/**',
          '**/analysis_options.yaml',
          '**/pubspec.yaml',
          '**/.gitignore',
          'pubspec.lock',
          '.fvmrc',
          '.fvm/fvm_config.json',
        ],
      ),
    ],
  );

  await ci.placeFileFromBase64(
    dir: WorkspacePaths.root.apps.dashboard.lib,
    fileName: 'firebase_options.dart',
    base64Content: Secrets.firebaseOptionsDartBase64.value,
  );

  await ci.dart.checkFormat();
  await ci.dart.analyze(fatalInfos: true);
  await ci.dart.test(dir: WorkspacePaths.root.openci);
}
