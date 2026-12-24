import 'dart:convert';
import 'dart:io';

import 'package:openci_workflow/openci_workflow.dart';

import '../../../generated/paths.g.dart';
import '../../../generated/secrets.g.dart';

Future<void> main() async {
  final dashboard = WorkspacePaths.root.apps.dashboard;
  final ci = await OpenCI.init(
    workflowName: 'ci: dashboard ios lightning verification',
    machine: MachineType.macOsLatest,
    flutterVersion: FlutterVersion.v3_50_3,
    currentWorkingDirectory: dashboard,
    ciTriggers: [CITrigger.pullRequest(branch: '*')],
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
  await ci.run(
    'shasum -a 256 /opt/openci/bin/build-ipa && xcodebuild -version',
  );
  await ci.flutter.pubGet(enforceLockfile: true);
  final number = ci.runNumber.toString();
  final timer = Stopwatch()..start();
  final archive = await ci.flutter.buildIosArchive(
    buildNumber: number,
    isLightning: true,
  );
  stdout.writeln('Archive elapsed ms ${timer.elapsedMilliseconds}');
  final app = '$archive/Products/Applications/Runner.app';
  for (final field in {
    '$app/Info.plist': 'CFBundleVersion',
    '$archive/Info.plist': 'ApplicationProperties.CFBundleVersion',
    '$archive/dSYMs/Runner.app.dSYM/Contents/Info.plist': 'CFBundleVersion',
  }.entries) {
    final result = await Process.run('/usr/bin/plutil', [
      '-extract',
      field.value,
      'raw',
      '-o',
      '-',
      field.key,
    ]);
    if (result.exitCode != 0 || (result.stdout as String).trim() != number) {
      throw StateError('Incorrect build number');
    }
  }
  final project = '${ci.workspacePath}/$dashboard';
  final source = await File('$project/lib/auth/auth_page.dart').readAsString();
  const before = 'Error reading Firebase config file:';
  const after = 'Failed to read Firebase config file:';
  final changed = source.contains(after);
  final code = latin1.decode(
    await File('$app/Frameworks/App.framework/App').readAsBytes(),
  );
  if (!code.contains(changed ? after : before) ||
      code.contains(changed ? before : after)) {
    throw StateError('Dart AOT does not match the current checkout');
  }
  stdout.writeln(
    'Verified build $number in app, archive and dSYM. Changed Dart text $changed',
  );
  await ci.run(
    'cd build/ios/archive/Runner.xcarchive/Products/Applications/Runner.app '
    '&& shasum -a 256 Runner Frameworks/App.framework/App',
  );
}
