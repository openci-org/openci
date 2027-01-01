import 'dart:io';

import 'package:openci_workflow/openci_workflow.dart';

import '../../../generated/paths.g.dart';
import '../../../generated/secrets.g.dart';
import '../release_profile.dart';

Future<void> main() async {
  final dashboard = WorkspacePaths.root.apps.dashboard;
  final ci = await OpenCI.init(
    workflowName: 'ci: dashboard ios release archive',
    machine: MachineType.macOsLatest,
    flutterVersion: FlutterVersion.v3_50_3,
    currentWorkingDirectory: dashboard,
    cancelPreviousRuns: true,
    ciTriggers: [
      CITrigger.pullRequest(
        branch: '*',
        pathsIgnore: [
          'supabase/**',
          'openci/supabase/**',
          '.vscode/settings.json',
        ],
      ),
    ],
  );

  await ci.placeFileFromBase64(
    dir: dashboard.lib,
    fileName: 'firebase_options.dart',
    base64Content: Secrets.firebaseOptionsDartBase64.value,
  );
  await ci.placeFileFromBase64(
    dir: dashboard.ios.runner,
    fileName: 'GoogleService-Info.plist',
    base64Content: Secrets.googleServiceInfoPlistBase64.value,
  );

  await ci.flutter.pubGet(enforceLockfile: true);
  final timer = Stopwatch()..start();
  final archive = await ci.flutter.buildIosArchive(
    dartDefines: dashboardRelease.defines,
    isLightning: true,
    buildNumber: ci.runNumber.toString(),
  );
  timer.stop();
  final runner = File('$archive/Products/Applications/Runner.app/Runner');
  stdout.writeln(
    'Archive ready in ${timer.elapsedMilliseconds} ms | $archive (Runner executable: ${await runner.length()} bytes)',
  );
}
