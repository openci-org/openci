import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';

void main() {
  late Directory workspace;

  setUp(() async {
    workspace = await Directory.systemTemp.createTemp('cache-workflow-test-');
    addTearDown(() => workspace.delete(recursive: true));
  });

  Future<List<dynamic>> runWorkflow({required bool enabled}) async {
    final config = (await Isolate.packageConfig)!.toFilePath();
    final result = await Process.run(
      Platform.resolvedExecutable,
      [
        '--packages=$config',
        'test/fixtures/cache_workflow.dart',
        workspace.absolute.path,
      ],
      includeParentEnvironment: false,
      environment: {
        'PATH': Platform.environment['PATH']!,
        if (enabled) ...{
          'OPENCI_CACHE_URL': 'https://guest.example/event',
          'OPENCI_CACHE_TOKEN': 'test-token',
        },
      },
    );
    expect(result.exitCode, 0, reason: result.stderr.toString());
    expect(result.stderr, isEmpty);
    return jsonDecode(result.stdout as String) as List<dynamic>;
  }

  test('ci.cache round trips relative and absolute file paths', () async {
    expect(await runWorkflow(enabled: true), [
      false,
      true,
      true,
      true,
      ['POST', 'GET', 'POST', 'PUT', 'POST', 'GET', 'POST', 'GET'],
    ]);
    for (final path in ['app/build/base.apk', 'restored.apk']) {
      expect(await File('${workspace.path}/$path').readAsString(), 'base');
    }
  });

  test('ci.cache skips all requests without a runner session', () async {
    expect(await runWorkflow(enabled: false), [false, false, false, false, []]);
    expect(
      await File('${workspace.path}/app/build/base.apk').exists(),
      isFalse,
    );
    expect(await File('${workspace.path}/restored.apk').exists(), isFalse);
  });
}
