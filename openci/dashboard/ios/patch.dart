import 'package:openci_workflow/openci_workflow.dart';
import 'package:openci_workflows/dashboard_patch_release.dart';

import '../../generated/paths.g.dart';
import '../../generated/secrets.g.dart';

Future<void> main() async {
  final dashboard = WorkspacePaths.root.apps.dashboard;
  final ci = await OpenCI.init(
    workflowName: 'Dashboard iOS Patch',
    flutterVersion: FlutterVersion.v3_50_3,
    cancelPreviousRuns: true,
    ciTriggers: [
      CITrigger.pullRequest(
        branch: '*',
        triggerPaths: [
          'apps/dashboard/ios/**',
          'apps/dashboard/lib/**',
          'apps/dashboard/assets/**',
          'apps/dashboard/pubspec.yaml',
          'apps/dashboard/shorebird.yaml',
          'packages/openci_shared/lib/**',
          'packages/openci_workflow/lib/**',
          'packages/*/pubspec.yaml',
          'openci/dashboard/ios/patch.dart',
          'openci/lib/dashboard_patch_release.dart',
          'openci/generated/**',
          'openci/pubspec.yaml',
          'pubspec.yaml',
          'pubspec.lock',
        ],
      ),
      CITrigger.push(
        branch: 'develop',
        triggerPaths: [
          'apps/dashboard/ios/**',
          'apps/dashboard/lib/**',
          'apps/dashboard/assets/**',
          'apps/dashboard/pubspec.yaml',
          'apps/dashboard/shorebird.yaml',
          'packages/openci_shared/lib/**',
          'packages/openci_workflow/lib/**',
          'packages/*/pubspec.yaml',
          'openci/dashboard/ios/patch.dart',
          'openci/lib/dashboard_patch_release.dart',
          'openci/generated/**',
          'openci/pubspec.yaml',
          'pubspec.yaml',
          'pubspec.lock',
        ],
      ),
    ],
    currentWorkingDirectory: dashboard,
  );

  final release = await findDashboardPatchRelease(
    directory: dashboard,
    platform: 'ios',
  );
  if (release == null) {
    throw StateError('No patch release found for dashboard iOS.');
  }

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

  final patchArgument = switch (ci.context) {
    PullRequestContext() => '--dry-run',
    PushContext(branch: 'develop') => '--track=stable',
    _ => throw StateError('Unsupported CI context: ${ci.context}'),
  };

  await ci.run(
    'CI=true shorebird patch ios --release-version=$release '
    '--no-codesign $patchArgument',
  );
}
