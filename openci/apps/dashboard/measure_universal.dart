import 'dart:io';

import 'package:openci_workflow/openci_workflow.dart';

import '../../generated/paths.g.dart';
import '../../generated/secrets.g.dart';

Future<void> main() async {
  final app = WorkspacePaths.root.apps.dashboard;
  final ci = await OpenCI.init(
    workflowName: 'bench: Dashboard release universal hit',
    machine: MachineType.linuxMedium,
    flutterVersion: FlutterVersion.v3_50_3,
    currentWorkingDirectory: app,
    ciTriggers: [
      CITrigger.pullRequest(
        branch: '*',
        triggerPaths: ['openci/apps/dashboard/measure_universal.dart'],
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

  const key = 'dashboard-release-universal-round1';
  const path = 'build/measure/base.apk';
  final total = Stopwatch()..start();
  final fetch = Stopwatch()..start();
  final found = await ci.cache.restore(key: key, path: path);
  stdout.writeln('MEASURE restore_ms=${fetch.elapsedMilliseconds} hit=$found');
  if (!found) throw StateError('Unexpected cache state');
  await ci.run('python3 ../../openci/apps/dashboard/measure.py universal hit');

  stdout.writeln(
    'MEASURE total_ms=${total.elapsedMilliseconds} ready_epoch_ms=${DateTime.now().millisecondsSinceEpoch}',
  );
  await ci.run('python3 ../../openci/apps/dashboard/measure.py universal old');
  final emulator = await ci.launchAndroidEmulator();
  try {
    await ci.run(
      'python3 ../../openci/apps/dashboard/measure.py universal smoke ${emulator.id}',
    );
  } finally {
    await emulator.dispose();
  }
}
