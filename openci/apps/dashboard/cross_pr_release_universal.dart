import 'package:openci_workflow/openci_workflow.dart';

import '../../generated/paths.g.dart';
import '../../generated/secrets.g.dart';

Future<void> main() async {
  final app = WorkspacePaths.root.apps.dashboard;
  final ci = await OpenCI.init(
    workflowName: 'bench: Dashboard release cross-PR universal',
    machine: MachineType.linuxMedium,
    flutterVersion: FlutterVersion.v3_50_3,
    currentWorkingDirectory: app,
    ciTriggers: [
      CITrigger.pullRequest(
        branch: '*',
        triggerPaths: ['openci/apps/dashboard/cross_pr_release_universal.dart'],
      ),
    ],
  );
  await ci.placeFileFromBase64(
    dir: app.android.app,
    fileName: 'google-services.json',
    base64Content: Secrets.googleServicesJsonBase64.value,
  );
  await ci.placeFileFromBase64(
    dir: app.lib,
    fileName: 'firebase_options.dart',
    base64Content: Secrets.firebaseOptionsDartBase64.value,
  );
  const script =
      'python3 ../../openci/apps/dashboard/verify_release.py universal 1002';
  await ci.run('$script prepare');
  await ci.flutter.buildApk(
    buildNumber: '1002',
    arm64Only: false,
    isLightning: true,
  );
  await ci.run('$script verify');
  final emulator = await ci.launchAndroidEmulator();
  try {
    await ci.run('$script smoke ${emulator.id}');
  } finally {
    await emulator.dispose();
  }
}
