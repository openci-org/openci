import 'dart:io';

import 'package:openci_workflow/openci_workflow.dart';
// Reuse the existing job-scoped upload endpoint for this experiment.
// ignore: implementation_imports
import 'package:openci_workflow/src/patrol/recording_upload.dart';

import '../../generated/paths.g.dart';
import '../../generated/secrets.g.dart';

Future<void> main() async {
  final dashboard = WorkspacePaths.root.apps.dashboard;
  final ci = await OpenCI.init(
    workflowName: 'Dashboard DroidSim Linux',
    machine: MachineType.linuxMedium,
    flutterVersion: FlutterVersion.v3_50_3,
    currentWorkingDirectory: dashboard,
    ciTriggers: [
      CITrigger.push(
        branch: 'experiment/dashboard-droidsim-linux',
        triggerPaths: [
          'apps/dashboard/android/app/src/droidsim/**',
          'apps/dashboard/integration_test/**',
          'openci/dashboard/android/droidsim_linux.*',
        ],
      ),
    ],
  );
  await runDroidSim(ci);
}

Future<void> runDroidSim(OpenCI ci) async {
  final dashboard = WorkspacePaths.root.apps.dashboard;
  for (final secret in [
    Secrets.dashboardPatrolEmail,
    Secrets.dashboardPatrolPassword,
  ]) {
    if (secret.value.isEmpty) throw StateError('Missing test account');
  }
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
  await ci.run('python3 -u ../../openci/dashboard/android/droidsim.py');
  final recordings = Directory(
    '${ci.workspacePath}/$dashboard/build/droidsim-video',
  );
  final links = await uploadPatrolRecordings(recordings);
  if (links.length != 1) throw StateError('Expected one recording');
  stdout.writeln('DroidSim recording: ${links.single}');
}
