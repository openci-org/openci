import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';

void main() {
  final sha = 'a' * 40;
  Future<ProcessResult> runPatch(Map<String, Object>? event) async {
    final dir = await Directory.systemTemp.createTemp('dashboard-patch-');
    addTearDown(() => dir.delete(recursive: true));
    await Directory('${dir.path}/apps/dashboard').create(recursive: true);
    final shorebird = File('${dir.path}/shorebird');
    await shorebird.writeAsString(r'''
#!/bin/sh
test "$1" = patch || exit 1
echo "$*"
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
        lib!.resolve('../apps/dashboard/ios/patch.dart').toFilePath(),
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

  const patch = '[STDOUT] patch ios --release-version=latest --no-codesign';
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
}
