import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';

import '../../../../apps/dashboard/release_profile.dart';

void main() {
  test(
    'builds an unsigned Dashboard archive without a Lightning runner',
    () async {
      final dir = await Directory.systemTemp.createTemp('dashboard-archive-');
      addTearDown(() => dir.delete(recursive: true));
      await Directory('${dir.path}/apps/dashboard').create(recursive: true);
      final flutter = File('${dir.path}/flutter');
      await flutter.writeAsString(r'''
#!/bin/sh
set -eu
test -s lib/firebase_options.dart
test -s ios/Runner/GoogleService-Info.plist
case "$*" in
  'pub get --enforce-lockfile') touch .resolved ;;
  "build ipa --release --no-codesign --build-number 42$EXPECTED_DEFINES")
    test -f .resolved
    app=build/ios/archive/Runner.xcarchive/Products/Applications/Runner.app
    mkdir -p "$app"
    echo runner > "$app/Runner" ;;
  *) exit 1 ;;
esac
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
          lib!.resolve('../apps/dashboard/ios/archive.dart').toFilePath(),
        ],
        workingDirectory: dir.path,
        includeParentEnvironment: false,
        environment: {
          'PATH': '${dir.path}:/usr/bin:/bin',
          'OPENCI_RUN_NUMBER': '42',
          'EXPECTED_DEFINES': dashboardRelease.defines.entries
              .map((e) => ' --dart-define ${e.key}=${e.value}')
              .join(),
          'FIREBASE_OPTIONS_DART_BASE64': 'e30=',
          'GOOGLE_SERVICE_INFO_PLIST_BASE64': 'e30=',
        },
      );
      expect(result.exitCode, 0, reason: result.stderr.toString());
      expect(
        result.stdout,
        contains('flutter build ipa --release --no-codesign'),
      );
      expect(result.stdout, contains('Archive ready in '));
      expect(
        result.stdout,
        contains('Runner.xcarchive (Runner executable: 7 bytes)'),
      );
    },
  );
}
