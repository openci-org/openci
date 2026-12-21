import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:openci_workflows/dashboard_patch_release.dart';
import 'package:test/test.dart';

void main() {
  final releases = jsonEncode({
    'status': 'success',
    'data': {
      'releases': [
        {
          'version': '2.5.1+130',
          'platform_statuses': {'android': 'active', 'ios': 'active'},
        },
        {
          'version': '2.5.2+100',
          'platform_statuses': {'android': 'active', 'ios': 'draft'},
        },
        {
          'version': '2.5.2+99',
          'platform_statuses': {'android': 'active'},
        },
      ],
    },
  });

  final sha = 'a' * 40;
  Future<ProcessResult> runPatch(Map<String, Object>? event) async {
    final dir = await Directory.systemTemp.createTemp('dashboard-patch-');
    addTearDown(() => dir.delete(recursive: true));
    final app = await Directory(
      '${dir.path}/apps/dashboard',
    ).create(recursive: true);
    await File('${app.path}/pubspec.yaml').writeAsString('version: 2.5.1+1\n');
    final shorebird = File('${dir.path}/shorebird');
    await shorebird.writeAsString('''
#!/bin/sh
case "\$1" in
  releases) echo '$releases' ;;
  patch) echo "\$*" ;;
  *) exit 1 ;;
esac
''');
    final chmod = await Process.run('chmod', ['+x', shorebird.path]);
    expect(chmod.exitCode, 0, reason: chmod.stderr.toString());
    final lib = await Isolate.resolvePackageUri(
      Uri.parse('package:openci_workflows/'),
    );
    return Process.run(
      Platform.resolvedExecutable,
      [
        '--packages=${(await Isolate.packageConfig)!.toFilePath()}',
        lib!.resolve('../dashboard/ios/patch.dart').toFilePath(),
      ],
      workingDirectory: dir.path,
      includeParentEnvironment: false,
      environment: {
        'PATH': '${dir.path}:/usr/bin:/bin',
        'SHOREBIRD_TOKEN': 'test-token',
        'FIREBASE_OPTIONS_DART_BASE64': 'e30=',
        'GOOGLE_SERVICE_INFO_PLIST_BASE64': 'e30=',
        if (event != null)
          'OPENCI_CONTEXT': jsonEncode({
            'schemaVersion': 1,
            'repository': {
              'owner': 'openci-org',
              'name': 'openci',
              'githubBaseUrl': 'https://github.com',
            },
            'jobId': 'job',
            'runId': 'run',
            'runNumber': 1,
            'checkoutSha': sha,
            ...event,
          }),
      },
    );
  }

  Map<String, Object> push(String branch) => {
    'event': 'push',
    'branch': branch,
    'commitSha': sha,
  };

  const patch = '[STDOUT] patch ios --release-version=2.5.1+130 --no-codesign';
  test('pull requests dry-run even when targeting develop', () async {
    final result = await runPatch({
      'event': 'pull_request',
      'number': 1,
      'headBranch': 'feature',
      'baseBranch': 'develop',
      'headSha': 'b' * 40,
      'baseSha': 'c' * 40,
    });
    expect(result.exitCode, 0, reason: result.stderr.toString());
    expect(result.stdout, contains('$patch --dry-run\n'));
    expect(result.stdout, isNot(contains('--track')));
    expect(result.stdout, isNot(contains('test-token')));
  });

  test('develop pushes publish to stable', () async {
    final result = await runPatch(push('develop'));
    expect(result.exitCode, 0, reason: result.stderr.toString());
    expect(result.stdout, contains('$patch --track=stable\n'));
  });

  test('other pushes and local runs fail before patching', () async {
    for (final event in [push('feature'), push('refs/tags/v2.5.1'), null]) {
      final result = await runPatch(event);
      expect(result.exitCode, isNot(0));
      expect(result.stderr, contains('Unsupported CI context'));
      expect(result.stdout, isNot(contains(patch)));
    }
  });

  test('uses the highest active build of the requested app version', () {
    expect(
      selectDashboardPatchRelease(
        releases,
        platform: 'android',
        versionName: '2.5.2',
      ),
      '2.5.2+100',
    );
  });

  test('waits for the requested version to be active on that platform', () {
    for (final versionName in ['2.5.2', '2.5.3']) {
      expect(
        selectDashboardPatchRelease(
          releases,
          platform: 'ios',
          versionName: versionName,
        ),
        isNull,
      );
    }
  });

  test('a failed release lookup cannot be treated as an unreleased app', () {
    expect(
      () => selectDashboardPatchRelease(
        '{"status":"error","error":{"code":"fetch_failed"}}',
        platform: 'android',
        versionName: '2.5.2',
      ),
      throwsFormatException,
    );
  });
}
