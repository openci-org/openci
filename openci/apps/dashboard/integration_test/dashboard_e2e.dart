import 'package:openci_workflow/openci_workflow.dart';

import '../../../generated/paths.g.dart';
import '../release_profile.dart';

Future<void> main() async {
  final dashboard = WorkspacePaths.root.apps.dashboard;
  final ci = await OpenCI.init(
    workflowName: 'ci: dashboard e2e tests',
    machine: MachineType.linuxMedium,
    flutterVersion: FlutterVersion.v3_50_3,
    currentWorkingDirectory: dashboard,
    cancelPreviousRuns: true,
    ciTriggers: [
      CITrigger.pullRequest(
        branch: '*',
        triggerPaths: [
          'apps/dashboard/android/**',
          'apps/dashboard/integration_test/**',
          'apps/dashboard/lib/auth/**',
          'apps/dashboard/lib/main.dart',
          'apps/dashboard/lib/root.dart',
          'apps/dashboard/lib/supabase/**',
          'apps/dashboard/test/**/*.dart',
          'packages/openci_integration_test/**',
          'packages/openci_workflow/**',
          'openci/apps/dashboard/integration_test/dashboard_e2e.dart',
          'openci/apps/dashboard/release_profile.dart',
          'openci/generated/**',
          '**/pubspec.yaml',
          'pubspec.yaml',
          'pubspec.lock',
        ],
      ),
      CITrigger.push(
        branch: 'develop',
        triggerPaths: [
          'apps/dashboard/android/**',
          'apps/dashboard/integration_test/**',
          'apps/dashboard/lib/auth/**',
          'apps/dashboard/lib/main.dart',
          'apps/dashboard/lib/root.dart',
          'apps/dashboard/lib/supabase/**',
          'apps/dashboard/test/**/*.dart',
          'packages/openci_integration_test/**',
          'packages/openci_workflow/**',
          'openci/apps/dashboard/integration_test/dashboard_e2e.dart',
          'openci/apps/dashboard/release_profile.dart',
          'openci/generated/**',
          '**/pubspec.yaml',
          'pubspec.yaml',
          'pubspec.lock',
        ],
      ),
    ],
  );

  await ci.runIntegrationTest(
    dartDefines: dashboardRelease.defines,
    cacheBaseApk: true,
    targets: const [('integration_test/app_startup_test.dart', [])],
  );
}
