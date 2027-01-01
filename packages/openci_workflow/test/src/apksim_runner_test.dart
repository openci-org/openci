import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openci_workflow/openci_workflow.dart';
import 'package:openci_workflow/src/apksim.dart';
import 'package:test/test.dart';

void main() {
  late Directory root;
  late String app;
  late File helper;
  late File gradle;
  late Map<String, String> environment;

  Future<void> script(File file, String body) async {
    await file.writeAsString('#!/bin/sh\nset -eu\n$body\n');
    expect((await Process.run('chmod', ['700', file.path])).exitCode, 0);
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('runner apk ');
    app = '${root.path}/app';
    await Directory('$app/integration_test').create(recursive: true);
    helper = File('${root.path}/build-apk');
    gradle = File('$app/gradle');
    await script(File('${root.path}/flutter'), r'''
test "$1" = build && test "$2" = apk
echo build >> gradle
''');
    environment = {
      'ANDROID_HOME': root.path,
      'OPENCI_CACHE_URL': 'https://guest.example/event',
      'OPENCI_CACHE_TOKEN': 'test-token',
    };
  });
  tearDown(() => root.delete(recursive: true));

  test(
    'reuses only versioned CLI bundles and apksim in a fresh HOME',
    () async {
      final home = await root.createTemp('isolated');
      final cli = '${root.path}/.android/cli';
      final cached = '${home.path}/.android/cli';
      final bundle = 'bundles/${'a' * 40}';
      const pack = 'packs/1.1.17205650/apksim';
      for (final file in [
        '$bundle/main.jar',
        '$pack/bin/apksim',
        'credentials.json',
        'bundles/lock',
        'bundles/unversioned/main.jar',
        'packs/lock',
        'packs/1.1.17205650/settings',
        'packs/1.1.17205650/other/bin/other',
        'packs/2.0.0/apksim/incomplete',
      ]) {
        await File('$cli/$file').create(recursive: true);
      }
      await Link('$cli/bundles/${'b' * 40}').create('$cli/$bundle');
      await Link(
        '$cli/packs/3.0.0/apksim',
      ).create('$cli/$pack', recursive: true);

      await seedApksimTools(home, root.path);
      final paths = await home
          .list(recursive: true, followLinks: false)
          .where((entry) => entry is! Directory)
          .map((entry) => entry.path)
          .toList();
      expect(paths, unorderedEquals(['$cached/$bundle', '$cached/$pack']));
      expect(await File('$cached/$bundle/main.jar').exists(), isTrue);
      expect(await File('$cached/$pack/bin/apksim').exists(), isTrue);
      await home.delete(recursive: true);
      expect(await File('$cli/$bundle/main.jar').exists(), isTrue);
      expect(await File('$cli/$pack/bin/apksim').exists(), isTrue);
    },
  );

  test(
    'missing or redirected CLI directories leave the test HOME empty',
    () async {
      final home = await root.createTemp('isolated');
      await seedApksimTools(home, null);
      await seedApksimTools(home, root.path);
      await File(
        '${root.path}/packs/1.2.3/apksim/bin/apksim',
      ).create(recursive: true);
      await Link(
        '${root.path}/.android/cli',
      ).create(root.path, recursive: true);
      await seedApksimTools(home, root.path);
      expect(await home.list().isEmpty, isTrue);
    },
  );

  Future<String> build({
    bool enabled = true,
    WorkflowContext? context,
    String? flavor,
    FlutterVersion version = FlutterVersion.v3_50_3,
  }) {
    final ci = OpenCI(
      workflowName: 'test',
      ciTriggers: const [],
      workspacePath: root.path,
      flutterVersion: version,
      context:
          context ??
          PullRequestContext(
            repository: WorkflowRepository(
              owner: 'test',
              name: 'app',
              githubBaseUrl: Uri.https('github.com'),
            ),
            jobId: 'job',
            runId: 'run',
            runNumber: 1,
            number: 1,
            headBranch: 'branch',
            baseBranch: 'main',
            headSha: 'head',
            baseSha: 'base',
            checkoutSha: 'merge',
          ),
    );
    return buildApk(
      ci,
      project: app,
      targets: const [
        ('integration_test/a b.dart', [Secret('PATH')]),
        ('integration_test/login.dart', []),
      ],
      cacheBaseApk: enabled,
      bundleRunnerCa: false,
      flavor: flavor,
      flutter: '${root.path}/flutter',
      runnerBuilder: helper.path,
      environment: environment,
    );
  }

  final push = PushContext(
    repository: WorkflowRepository(
      owner: 'test',
      name: 'app',
      githubBaseUrl: Uri.https('github.com'),
    ),
    jobId: 'job',
    runId: 'run',
    runNumber: 1,
    branch: 'team/trunk',
    commitSha: 'commit',
    checkoutSha: 'commit',
  );

  test('a push uses the runner only with an executor cache session', () async {
    await script(helper, r'''
test "$8" = --flavor && test "$9" = prod
mkdir -p build/app/outputs/flutter-apk
echo built > build/app/outputs/flutter-apk/app-prod-debug.apk
''');
    final apk = await build(context: push, flavor: 'prod');
    expect(await File(apk).readAsString(), 'built\n');
    expect(await gradle.exists(), isFalse);
    await build(context: push, enabled: false);
    environment.remove('OPENCI_CACHE_TOKEN');
    await build(context: push);
    expect(await gradle.readAsLines(), ['build', 'build']);
  });

  test('only PRs download and run the pinned Supabase debug helper', () async {
    await script(helper, r'''
test "$1" = v1 && test "$3" = --debug && test "$5" = android-x64
test "$OPENCI_CACHE_BACKEND" = supabase
mkdir -p build/app/outputs/flutter-apk
echo pinned > build/app/outputs/flutter-apk/app-debug.apk
''');
    final bytes = await helper.readAsBytes();
    await script(helper, 'exit 1');
    final digest = sha256.convert(bytes).toString();
    environment['OPENCI_CACHE_BACKEND'] = 'supabase';
    environment['OPENCI_CACHE_URL'] =
        'https://ci.example/functions/v1/build-cache';
    environment['OPENCI_LIGHTNING_SHA256'] = digest;
    var requests = 0;
    await http.runWithClient(
      () async {
        await build(context: push);
        expect(requests, 0);
        expect(await gradle.readAsLines(), ['build']);
        final apk = await build();
        expect(await File(apk).readAsString(), 'pinned\n');
        expect(requests, 1);
        expect(await gradle.readAsLines(), ['build']);
      },
      () => MockClient((get) async {
        requests++;
        expect(get.method, 'GET');
        expect(
          get.headers['x-openci-cache-key'],
          'lightning-helper-v1-$digest',
        );
        return http.Response.bytes(
          bytes,
          200,
          headers: {
            'x-openci-cache-size': bytes.length.toString(),
            'x-amz-meta-sha256': digest,
          },
        );
      }),
    );
  });

  test(
    'passes the suite, stable targets and define path to the runner',
    () async {
      await script(helper, r'''
test "$1" = v1
test "$3" = --debug && test "$4" = --target-platform && test "$5" = android-x64
test "$6" = -t && test -f "$7"
defines="${8#--dart-define-from-file=}"
test -f "$defines"
printf '%s' "$defines" > defines-path
printf '%s' "$2" > metadata
printf '%s\n' "$@" > arguments
mkdir -p build/app/outputs/flutter-apk
echo built > build/app/outputs/flutter-apk/app-debug.apk
''');
      final apk = await build();
      expect(await File(apk).readAsString(), 'built\n');
      expect(await gradle.exists(), isFalse);
      expect(jsonDecode(await File('$app/metadata').readAsString()), {
        'workspace': root.path,
        'flutterVersion': '3.50.3',
        'targets': ['integration_test/a b.dart', 'integration_test/login.dart'],
        'bundleRunnerCa': false,
      });
      final args = await File('$app/arguments').readAsString();
      expect(args, isNot(contains('test-token')));
      expect(args, isNot(contains(Platform.environment['PATH']!)));
      final path = await File('$app/defines-path').readAsString();
      expect(await File(path).exists(), isFalse);
      expect(Directory('$app/integration_test').listSync(), isEmpty);
    },
  );

  test('missing and unsupported helpers fall back once each', () async {
    await build();
    await script(helper, 'exit 78');
    await build();
    expect(await gradle.readAsLines(), ['build', 'build']);
  });

  test(
    'passes the original flavor and uses the lowercase runner APK',
    () async {
      await script(helper, r'''
test "$8" = --flavor && test "$9" = demoProd
test -s "${10#--dart-define-from-file=}"
mkdir -p build/app/outputs/flutter-apk
echo built > build/app/outputs/flutter-apk/app-demoprod-debug.apk
''');
      final apk = await build(flavor: 'demoProd');
      expect(apk, '$app/build/app/outputs/flutter-apk/app-demoprod-debug.apk');
      expect(await File(apk).readAsString(), 'built\n');
      expect(await gradle.exists(), isFalse);
    },
  );

  test('an older runner falls back once with the same flavor', () async {
    await script(helper, r'''
test "$8" = --flavor && test "$9" = demoProd
echo runner >> gradle
exit 78
''');
    await script(File('${root.path}/flutter'), r'''
test "$1" = build && test "$2" = apk
test "$8" = --flavor && test "$9" = demoProd
test -s "${10#--dart-define-from-file=}"
echo build >> gradle
''');
    await build(flavor: 'demoProd');
    expect(await gradle.readAsLines(), ['runner', 'build']);
  });

  test('never invokes the runner for ineligible requests', () async {
    await script(helper, 'exit 1');
    await build(enabled: false);
    await build(enabled: false, flavor: 'prod');
    await build(context: const LocalContext());
    await build(version: FlutterVersion.v3_47_8);
    environment.remove('OPENCI_CACHE_TOKEN');
    await build();
    expect(await gradle.readAsLines(), hasLength(5));
  });

  test(
    'a real failure or missing APK does not trigger a second build',
    () async {
      for (final code in [1, 0]) {
        await script(helper, 'exit $code');
        await expectLater(build(), throwsStateError);
        expect(await gradle.exists(), isFalse);
        expect(Directory('$app/integration_test').listSync(), isEmpty);
      }
    },
  );
}
