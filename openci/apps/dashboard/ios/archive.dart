import 'dart:io';

import 'package:openci_workflow/openci_workflow.dart';

import '../../../generated/paths.g.dart';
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
