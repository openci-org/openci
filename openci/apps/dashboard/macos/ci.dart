import 'package:openci_workflow/openci_workflow.dart';

import '../../../generated/paths.g.dart';
import '../../../generated/secrets.g.dart';

Future<void> main() async {
  final dashboard = WorkspacePaths.root.apps.dashboard;
  final ci = await OpenCI.init(
    workflowName: 'ci: dashboard macos release checks',
    machine: MachineType.macOsLatest,
    flutterVersion: FlutterVersion.v3_50_3,
    cancelPreviousRuns: true,
    currentWorkingDirectory: dashboard,
    ciTriggers: [
      CITrigger.pullRequest(
        branch: '*',
        triggerPaths: [
          'apps/dashboard/macos/**',
          'apps/dashboard/pubspec.yaml',
          'apps/dashboard/tool/prepare_release.dart',
          'openci/apps/dashboard/macos/ci.dart',
          'openci/apps/dashboard/release_profile.dart',
          'packages/openci_workflow/**',
          'supabase/functions/_shared/orchard*.ts',
          'supabase/functions/build-worker/orchard_step.dart',
        ],
      ),
    ],
  );

  await ci.placeFileFromBase64(
    dir: dashboard.lib,
    fileName: 'firebase_options.dart',
    base64Content: Secrets.firebaseOptionsDartBase64.value,
  );
  await ci.flutter.unitTests(excludeTags: 'golden');
  await ci.run('dart tool/prepare_release.dart');
  const configure =
      'flutter build macos --release --config-only --no-pub '
      '--dart-define-from-file=build/dashboard-defines.json';
  // Retry a failed Swift package fetch using the same cache.
  await ci.run('$configure || $configure');
  await ci.run(
    'xcodebuild -workspace macos/Runner.xcworkspace -scheme Runner '
    '-configuration Release -destination generic/platform=macOS '
    '-derivedDataPath build/macos '
    '-clonedSourcePackagesDirPath build/macos/SourcePackages '
    '-archivePath build/macos/OpenCI.xcarchive CODE_SIGNING_ALLOWED=NO archive',
  );
}
