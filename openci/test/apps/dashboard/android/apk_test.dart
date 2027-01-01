import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';

import '../../../../apps/dashboard/release_profile.dart';

void main() {
  for (final producesApk in [true, false]) {
    test(
      producesApk
          ? 'builds the Dashboard release APK without a Lightning runner'
          : 'fails if Flutter exits successfully without producing an APK',
      () async {
        final dir = await Directory.systemTemp.createTemp('dashboard-apk-');
        addTearDown(() => dir.delete(recursive: true));
        await File(
          '${dir.path}/engine/src/flutter/testing/android/native_activity/debug.keystore',
        ).create(recursive: true);
        final flutter = File('${dir.path}/flutter');
        await flutter.writeAsString('''#!${Platform.resolvedExecutable}
import 'dart:io';
void main(List<String> arguments) {
  final args = arguments.toList();
  final expected = Platform.environment['EXPECTED_DEFINES'];
  if (expected != null) {
    const prefix = '--dart-define-from-file=';
    final option = args.removeLast();
    if (!option.startsWith(prefix) ||
        File(option.substring(prefix.length)).readAsStringSync() != expected) {
      exit(1);
    }
  }
  if (args.join(' ') != 'build apk --release --build-number=42' ||
      !File('lib/firebase_options.dart').existsSync() ||
      !File('android/app/google-services.json').existsSync() ||
      !File('android/key.properties').readAsStringSync().contains('debug.keystore')) {
    exit(1);
  }
  if ($producesApk) {
    File('build/app/outputs/flutter-apk/app-release.apk')
      ..createSync(recursive: true)
      ..writeAsStringSync('apk');
  }
}
''');
        final chmod = await Process.run('chmod', ['+x', flutter.path]);
        expect(chmod.exitCode, 0, reason: chmod.stderr.toString());
        final lib = await Isolate.resolvePackageUri(
          Uri.parse('package:openci_workflows/'),
        );
        final result = await Process.run(
          Platform.resolvedExecutable,
          [
            '--packages=${(await Isolate.packageConfig)!.toFilePath()}',
            lib!.resolve('../apps/dashboard/android/apk.dart').toFilePath(),
          ],
          workingDirectory: dir.path,
          includeParentEnvironment: false,
          environment: {
            'PATH': '${dir.path}:/usr/bin:/bin',
            'FLUTTER_ROOT': dir.path,
            'OPENCI_RUN_NUMBER': '42',
            if (dashboardRelease.defines.isNotEmpty)
              'EXPECTED_DEFINES': jsonEncode(dashboardRelease.defines),
            'FIREBASE_OPTIONS_DART_BASE64': 'e30=',
            'GOOGLE_SERVICES_JSON_BASE64': 'e30=',
          },
        );
        if (producesApk) {
          expect(result.exitCode, 0, reason: result.stderr.toString());
          expect(result.stdout, contains('APK ready in '));
          expect(result.stdout, contains('app-release.apk (3 bytes)'));
        } else {
          expect(result.exitCode, isNot(0));
          expect(result.stderr, contains('did not produce a new release APK'));
        }
        final properties = File(
          '${dir.path}/apps/dashboard/android/key.properties',
        );
        expect(await properties.exists(), isFalse);
      },
    );
  }
}
