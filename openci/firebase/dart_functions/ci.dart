import 'package:openci_workflow/openci_workflow.dart';

import '../../generated/paths.g.dart';

Future<void> main() async {
  final openCI = await OpenCI.init(
    workflowName: 'ci: firebase functions dart',
    flutterVersion: FlutterVersion.v3_50_3,
    cancelPreviousRuns: true,
    ciTriggers: [
      CITrigger.pullRequest(
        branch: '*',
        triggerPaths: [
          'firebase/dart_functions/**',
          'packages/openci_shared/**',
          'analysis_options.yaml',
          'openci/firebase/dart_functions/ci.dart',
          'packages/openci_workflow/**',
          'openci/generated/**',
          '**/pubspec.yaml',
          'pubspec.lock',
          '.fvmrc',
        ],
      ),
      CITrigger.push(
        branch: 'develop',
        triggerPaths: [
          'firebase/dart_functions/**',
          'packages/openci_shared/**',
          'analysis_options.yaml',
          'openci/firebase/dart_functions/ci.dart',
          'packages/openci_workflow/**',
          'openci/generated/**',
          '**/pubspec.yaml',
          'pubspec.lock',
          '.fvmrc',
        ],
      ),
    ],
    currentWorkingDirectory: WorkspacePaths.root.firebase.dartFunctions,
    machine: MachineType.linuxMedium,
  );

  await openCI.dart.analyze(fatalInfos: true);
  await openCI.dart.test();
}
