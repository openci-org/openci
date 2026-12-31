import 'package:openci_workflow/openci_workflow.dart';

import '../../generated/paths.g.dart';
import '../../generated/secrets.g.dart';

Future<void> main() async {
  final dashboard = WorkspacePaths.root.apps.dashboard;
  final ci = await OpenCI.init(
    workflowName: 'ci: dashboard',
    machine: MachineType.linuxMedium,
    flutterVersion: FlutterVersion.v3_50_3,
    currentWorkingDirectory: dashboard,
    cancelPreviousRuns: true,
    ciTriggers: [
      CITrigger.pullRequest(
        branch: '*',
        triggerPaths: [
          'apps/dashboard/**',
          'packages/openci_shared/**',
          'packages/openci_integration_test/**',
          'packages/openci_workflow/**',
          'openci/apps/dashboard/ci.dart',
          'openci/generated/**',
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
          'apps/dashboard/**',
          'packages/openci_shared/**',
          'packages/openci_integration_test/**',
          'packages/openci_workflow/**',
          'openci/apps/dashboard/ci.dart',
          'openci/generated/**',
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
  // For self-hosted CI verification, set FIREBASE_OPTIONS_DART_BASE64 to the
  // Base64-encoded contents of apps/dashboard/test/firebase/fork_options.dart.
  await ci.placeFileFromBase64(
    dir: dashboard.lib,
    fileName: 'firebase_options.dart',
    base64Content: Secrets.firebaseOptionsDartBase64.value,
  );
  await ci.dart.analyze(fatalInfos: true);
  await ci.flutter.unitTests(noPub: true, excludeTags: 'golden');
}
