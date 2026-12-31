import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openci_workflow/openci_workflow.dart';
import 'package:openci_workflow/src/flutter/build_release_apk.dart';
import 'package:test/test.dart';

void main() {
  late Directory root;
  late String project;
  late Map<String, String> env;
  late File runner;
  late File flutter;
  late File request;
  late File commands;

  final repository = WorkflowRepository(
    owner: 'test',
    name: 'app',
    githubBaseUrl: Uri.https('github.com'),
  );
  final pr = PullRequestContext(
    repository: repository,
    jobId: 'job',
    runId: 'run',
    runNumber: 11,
    number: 1,
    headBranch: 'feature',
    baseBranch: 'main',
    headSha: 'head',
    baseSha: 'base',
    checkoutSha: 'merge',
  );
  final push = PushContext(
    repository: repository,
    jobId: 'job',
    runId: 'run',
    runNumber: 11,
    branch: 'main',
    commitSha: 'commit',
    checkoutSha: 'commit',
  );

  Future<void> script(File file, String body) async {
    await file.writeAsString('#!/bin/sh\nset -eu\n$body\n');
    expect((await Process.run('chmod', ['700', file.path])).exitCode, 0);
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('release sdk ');
    project = '${root.path}/app';
    await Directory(project).create();
    runner = File('${root.path}/runner');
    flutter = File('${root.path}/flutter');
    request = File('$project/request');
    commands = File('$project/commands');
    env = {
      'ANDROID_HOME': root.path,
      'OPENCI_CACHE_URL': 'https://guest.example/event',
      'OPENCI_CACHE_TOKEN': 'test-token',
    };
    await script(runner, r'''
test "$#" = 2 && test "$1" = release-v1
printf '%s' "$2" > request
if [ -n "${RUNNER_STATUS:-}" ]; then exit "$RUNNER_STATUS"; fi
mkdir -p build/app/outputs/flutter-apk
echo apk > build/app/outputs/flutter-apk/app-demoprod-release.apk
''');
    await script(flutter, r'''
printf '%s\n' "$@" >> commands
for arg in "$@"; do
  case "$arg" in
    --dart-define-from-file=*) cat "${arg#*=}" > defines ;;
  esac
done
exit "${FLUTTER_STATUS:-0}"
''');
  });
  tearDown(() => root.delete(recursive: true));

  Future<void> build({
    WorkflowContext? context,
    FlutterVersion version = FlutterVersion.v3_50_3,
    MachineType machine = MachineType.linuxMedium,
    bool arm64Only = true,
    String? flavor = 'demoProd',
    String? number = '1002',
    Map<String, String> defines = const {'KEY': 'private-marker'},
  }) => buildReleaseApk(
    OpenCI(
      workflowName: 'test',
      ciTriggers: const [],
      workspacePath: root.path,
      flutterVersion: version,
      machine: machine,
      context: context ?? pr,
    ),
    project: project,
    flavor: flavor,
    dartDefines: defines,
    buildNumber: number,
    arm64Only: arm64Only,
    runnerBuilder: runner.path,
    flutter: flutter.path,
    environment: env,
  );

  test('sends only metadata and cleans up the define file', () async {
    await build();
    final raw = await request.readAsString();
    final data = jsonDecode(raw) as Map<String, dynamic>;
    expect(data, {
      'workspace': root.path,
      'flutterVersion': '3.50.3',
      'flavor': 'demoProd',
      'buildNumber': '1002',
      'arm64Only': true,
      'definesFile': isA<String>(),
    });
    expect(raw, isNot(contains('private-marker')));
    expect(await File(data['definesFile'] as String).exists(), isFalse);
    expect(await commands.exists(), isFalse);
  });

  test(
    'does not use release caching on pushes, locally, or without a supported session',
    () async {
      await build(context: push);
      await build(context: const LocalContext());
      await build(machine: MachineType.macOsLatest);
      await build(version: FlutterVersion.v3_47_8);
      env.remove('OPENCI_CACHE_TOKEN');
      await build();
      expect(await request.exists(), isFalse);
      expect(
        (await commands.readAsLines()).where((arg) => arg == 'apk'),
        hasLength(5),
      );
    },
  );

  test(
    'an older runner preserves every option on a single Gradle build',
    () async {
      env['RUNNER_STATUS'] = '78';
      await build();
      final args = await commands.readAsLines();
      expect(args, [
        'build',
        'apk',
        '--release',
        '--target-platform',
        'android-arm64',
        '--flavor',
        'demoProd',
        '--build-number=1002',
        startsWith('--dart-define-from-file='),
      ]);
      expect(
        await File('$project/defines').readAsString(),
        '{"KEY":"private-marker"}',
      );
      expect(await File(args.last.split('=').last).exists(), isFalse);
      expect(args.join(), isNot(contains('private-marker')));
    },
  );

  test('a missing helper keeps the default universal build', () async {
    await runner.delete();
    await build(arm64Only: false, flavor: null, number: null, defines: {});
    expect(await commands.readAsLines(), ['build', 'apk', '--release']);
  });

  test('runs a verified helper even on images without Lightning', () async {
    final bytes = await runner.readAsBytes();
    await runner.delete();
    final digest = sha256.convert(bytes).toString();
    env['OPENCI_CACHE_BACKEND'] = 'supabase';
    env['OPENCI_CACHE_URL'] = 'https://ci.example/functions/v1/build-cache';
    env['OPENCI_LIGHTNING_SHA256'] = digest;
    await http.runWithClient(
      () => build(),
      () => MockClient((get) async {
        expect(get.method, 'GET');
        expect(
          get.headers['x-openci-cache-key'],
          'lightning-helper-v1-$digest',
        );
        expect(get.followRedirects, isFalse);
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
    expect(await request.exists(), isTrue);
    expect(await commands.exists(), isFalse);
  });

  test('runner errors or missing output never run a second build', () async {
    for (final status in ['1', '64', '0']) {
      env['RUNNER_STATUS'] = status;
      await expectLater(build(), throwsStateError);
      final data =
          jsonDecode(await request.readAsString()) as Map<String, dynamic>;
      expect(await File(data['definesFile'] as String).exists(), isFalse);
    }
    expect(await commands.exists(), isFalse);
  });

  test('Gradle failures propagate after cleanup', () async {
    env['RUNNER_STATUS'] = '78';
    env['FLUTTER_STATUS'] = '78';
    await expectLater(build(), throwsStateError);
    final args = await commands.readAsLines();
    expect(args.where((arg) => arg == 'apk'), hasLength(1));
    expect(await File(args.last.split('=').last).exists(), isFalse);
  });
}
