import 'package:openci_workflow/openci_workflow.dart';

import '../generated/paths.g.dart';

Future<void> main() async {
  final openCI = await OpenCI.init(
    workflowName: 'ci: Supabase planner',
    flutterVersion: FlutterVersion.v3_50_3,
    cancelPreviousRuns: true,
    ciTriggers: [
      CITrigger.pullRequest(
        branch: '*',
        triggerPaths: [
          'supabase/planner/**',
          'analysis_options.yaml',
          'openci/supabase/planner.dart',
          'packages/openci_workflow/**',
          'openci/generated/**',
          '.gitignore',
          '**/pubspec.yaml',
          'pubspec.lock',
          '.fvmrc',
          '.fvm/fvm_config.json',
        ],
      ),
      CITrigger.push(
        branch: 'develop',
        triggerPaths: [
          'supabase/planner/**',
          'analysis_options.yaml',
          'openci/supabase/planner.dart',
          'packages/openci_workflow/**',
          'openci/generated/**',
          '.gitignore',
          '**/pubspec.yaml',
          'pubspec.lock',
          '.fvmrc',
          '.fvm/fvm_config.json',
        ],
      ),
    ],
    currentWorkingDirectory: WorkspacePaths.root.supabase.planner,
    machine: MachineType.linuxMedium,
  );

  await openCI.dart.checkFormat();
  await openCI.dart.analyze(fatalInfos: true);
  await openCI.dart.test();
}
