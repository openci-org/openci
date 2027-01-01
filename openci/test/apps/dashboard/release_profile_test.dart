import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';

import '../../../apps/dashboard/release_profile.dart';

void main() {
  const url = 'https://dashboard.example.test';
  const publicKey = 'sb_publishable_test-1';

  test(
    'native builds replace stale settings with the release profile',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'dashboard-release-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}/build/dashboard-defines.json');
      await file.create(recursive: true);
      await file.writeAsString('{"SUPABASE_URL":"https://old.example.test"}');
      final lib = await Isolate.resolvePackageUri(
        Uri.parse('package:openci_workflows/'),
      );
      final tool = lib!.resolve(
        '../../apps/dashboard/tool/prepare_release.dart',
      );
      final result = await Process.run(
        Platform.resolvedExecutable,
        [tool.toFilePath()],
        workingDirectory: directory.path,
      );
      expect(result.exitCode, 0, reason: result.stderr.toString());
      expect(jsonDecode(await file.readAsString()), dashboardRelease.defines);
    },
  );

  test('Firebase retains the original build without any Dart defines', () {
    expect(const DashboardReleaseProfile.firebase().defines, isEmpty);
  });

  test(
    'Supabase uses only public client configuration and optional billing',
    () {
      for (final billing in [false, true]) {
        final profile = DashboardReleaseProfile.supabase(
          origin: url,
          publishableKey: publicKey,
          cloudBilling: billing,
        );
        expect(profile.defines, {
          'SUPABASE_URL': url,
          'SUPABASE_PUBLISHABLE_KEY': publicKey,
          if (billing) 'GENUINECI_CLOUD_BILLING': 'true',
        });
      }
    },
  );

  test('refuses malformed origins or secrets before building', () {
    for (final origin in [
      '',
      'http://example.test',
      'https://user:pass@example.test',
      '$url/path',
      '$url?query',
      '$url#fragment',
    ]) {
      expect(
        () => DashboardReleaseProfile.supabase(
          origin: origin,
          publishableKey: publicKey,
        ).defines,
        throwsStateError,
      );
    }
    for (final key in [
      '',
      'sb_publishable_',
      'sb_secret_test',
      'eyJ.test.jwt',
    ]) {
      expect(
        () => DashboardReleaseProfile.supabase(
          origin: url,
          publishableKey: key,
        ).defines,
        throwsStateError,
      );
    }
  });
}
