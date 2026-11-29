import 'package:openci_workflow/openci_workflow.dart';

import '../../generated/paths.g.dart';
import '../../generated/secrets.g.dart';

Future<void> main() async {
  final dashboard = WorkspacePaths.root.apps.dashboard;
  final ci = await OpenCI.init(
    workflowName: 'macOS release checks',
    flutterVersion: FlutterVersion.v3_47_8.value,
    cancelPreviousRuns: true,
    currentWorkingDirectory: dashboard,
    ciTriggers: [
      CITrigger.pullRequest(
        branch: '*',
        paths: [
          'apps/dashboard/**',
          'packages/openci_shared/**',
          'openci/dashboard/macos/ci.dart',
          'openci/pubspec.yaml',
          'pubspec.yaml',
          'pubspec.lock',
          '.fvmrc',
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
  await ci.run('flutter test --no-pub --tags golden');
  const configure = 'flutter build macos --release --config-only --no-pub';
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
