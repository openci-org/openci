import 'package:openci_workflow/openci_workflow.dart';

import '../../generated/paths.g.dart';
import '../../generated/secrets.g.dart';

Future<void> main() async {
  final dashboard = WorkspacePaths.root.apps.dashboard;
  final ci = await OpenCI.init(
    workflowName: 'Dashboard Android Patrol',
    machine: MachineType.linuxMedium,
    flutterVersion: FlutterVersion.v3_47_8,
    currentWorkingDirectory: dashboard,
    cancelPreviousRuns: true,
    ciTriggers: [
      CITrigger.pullRequest(
        branch: '*',
        triggerPaths: [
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
  await ci.patrol.prepareApk(targets: ['patrol_test/smoke_test.dart']);

  final emulator = await ci.launchAndroidEmulator();
  try {
    await ci.patrol.testWithoutBuilding(
      device: emulator.id,
      captureVideo: true,
    );
  } finally {
    await emulator.dispose();
  }
}
