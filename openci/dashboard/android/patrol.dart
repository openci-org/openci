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
          'openci/tool/prepare_dashboard_android.sh',
          'openci/tool/run_dashboard_android_patrol.sh',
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
  await ci.run(
    'bash ../../openci/tool/prepare_dashboard_android.sh --gradle-only',
  );
  await ci.run('bash ../../openci/tool/run_dashboard_android_patrol.sh');
}
