import 'dart:io';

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
          'apps/dashboard/lib/**',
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
  await ci.placeFileFromBase64(
    dir: dashboard.lib,
    fileName: 'firebase_options.dart',
    base64Content: Secrets.firebaseOptionsDartBase64.value,
  );
  final credentials = File('${ci.workspacePath}/$dashboard/.patrol.env');
  await credentials.create(exclusive: true);
  try {
    await credentials.writeAsString(
      'DASHBOARD_PATROL_EMAIL="${Secrets.dashboardPatrolEmail.value}"\n'
      'DASHBOARD_PATROL_PASSWORD="${Secrets.dashboardPatrolPassword.value}"\n',
    );
    await ci.patrol.prepareApk(targets: ['patrol_test/app_startup_test.dart']);
  } finally {
    await credentials.delete();
  }

  final emulator = await ci.launchAndroidEmulator();
  try {
    await ci.patrol.testWithoutBuilding(device: emulator.id);
  } finally {
    await emulator.dispose();
  }
}
