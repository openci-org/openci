import 'dart:io';

import 'package:openci_workflow/openci_workflow.dart';

import '../../../generated/paths.g.dart';
import '../../../generated/secrets.g.dart';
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

  // The fork fixture compiles, but conflicts with the native Firebase app.
  final options = File('${dashboard.lib}/firebase_options.dart');
  final fixture = File('${dashboard.test.firebase}/fork_options.dart');
  if (await options.readAsString() == await fixture.readAsString()) {
    throw StateError(
      'Dashboard E2E requires Firebase options matching google-services.json.',
    );
  }

  await ci.runIntegrationTest(
    dartDefines: dashboardRelease.defines,
    cacheBaseApk: true,
    targets: const [('integration_test/app_startup_test.dart', [])],
  );
}
