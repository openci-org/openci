import 'package:openci_workflow/openci_workflow.dart';

import '../../generated/paths.g.dart';
import '../../generated/secrets.g.dart';

Future<void> main() async {
  final dashboard = WorkspacePaths.root.apps.dashboard;
  final ci = await OpenCI.init(
    workflowName: 'Dashboard Android Patrol',
    machine: MachineType.linuxLarge,
    flutterVersion: FlutterVersion.v3_47_8.value,
    currentWorkingDirectory: dashboard,
    cancelPreviousRuns: true,
    ciTriggers: [
      CITrigger.pullRequest(
        branch: '*',
        paths: [
          'apps/dashboard/android/**',
          'apps/dashboard/patrol_test/**',
          'packages/openci_workflow/**',
          'openci/dashboard/android/patrol.dart',
          'openci/generated/**',
          '**/pubspec.yaml',
          'pubspec.yaml',
          'pubspec.lock',
        ],
      ),
    ],
  );

  await ci.placeFileFromBase64(
    dir: dashboard.android.app,
    fileName: 'google-services.json',
    base64Content: Secrets.googleServicesJsonBase64.value,
  );
  await ci.patrol.prepareApk(
    targets: ['patrol_test/smoke_test.dart'],
    stopGradleDaemon: true,
  );

  final emulator = await ci.launchAndroidEmulator();
  try {
    await ci.patrol.testWithoutBuilding(device: emulator.id);
  } finally {
    await emulator.dispose();
  }
}
