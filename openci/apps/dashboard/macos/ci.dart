import 'package:openci_workflow/openci_workflow.dart';

import '../../../generated/paths.g.dart';
import '../../../generated/secrets.g.dart';

Future<void> main() async {
  final dashboard = WorkspacePaths.root.apps.dashboard;
  final ci = await OpenCI.init(
    workflowName: 'ci: dashboard macos release checks',
    flutterVersion: FlutterVersion.v3_50_3,
    cancelPreviousRuns: true,
    currentWorkingDirectory: dashboard,
    ciTriggers: [],
  );

  await ci.placeFileFromBase64(
    dir: dashboard.lib,
    fileName: 'firebase_options.dart',
    base64Content: Secrets.firebaseOptionsDartBase64.value,
  );
  await ci.flutter.unitTests(excludeTags: 'golden');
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
