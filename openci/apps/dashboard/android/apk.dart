import 'dart:io';

import 'package:openci_workflow/openci_workflow.dart';

import '../../../generated/paths.g.dart';
import '../../../generated/secrets.g.dart';
import '../release_profile.dart';

Future<void> main() async {
  final dashboard = WorkspacePaths.root.apps.dashboard;
  final ci = await OpenCI.init(
    workflowName: 'ci: dashboard android release apk',
    machine: MachineType.linuxMedium,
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

  // Lightning needs the same signer on fresh VMs. PR builds use Flutter's
  // public test key and never need the Play upload key.
  final flutterRoot = Platform.environment['FLUTTER_ROOT']!;
  final keystore = await File(
    '$flutterRoot/engine/src/flutter/testing/android/native_activity/debug.keystore',
  ).resolveSymbolicLinks();
  final properties = File('${dashboard.android}/key.properties');
  await properties.create(exclusive: true);
  try {
    await properties.writeAsString(
      'storeFile=$keystore\n'
      'keyAlias=androiddebugkey\n'
      'storePassword=android\n'
      'keyPassword=android\n',
    );
    final apk = File(
      '$dashboard/build/app/outputs/flutter-apk/app-release.apk',
    );
    final previous = await apk.stat();
    final timer = Stopwatch()..start();
    await ci.flutter.buildApk(
      dartDefines: dashboardRelease.defines,
      isLightning: true,
      buildNumber: ci.runNumber.toString(),
    );
    timer.stop();
    final result = await apk.stat();
    if (result.type != FileSystemEntityType.file ||
        result.size == 0 ||
        result.changed == previous.changed) {
      throw StateError('Flutter did not produce a new release APK.');
    }
    stdout.writeln(
      'APK ready in ${timer.elapsedMilliseconds} ms | ${apk.path} (${result.size} bytes)',
    );
  } finally {
    await properties.delete();
  }
}
