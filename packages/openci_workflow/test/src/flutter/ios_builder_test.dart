import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openci_workflow/openci_workflow.dart';
import 'package:openci_workflow/src/flutter/build_signed_ipa.dart';
import 'package:openci_workflow/src/flutter/ios_builder.dart';
import 'package:test/test.dart';

void main() {
  late Directory root;
  late File helper;
  late File request;
  late File runner;
  late Map<String, String> env;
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

  setUp(() async {
    root = await Directory.systemTemp.createTemp('ios sdk ');
    helper = File('${root.path}/runner');
    request = File('${root.path}/app/request');
    await request.parent.create();
    runner = File(
      '${request.parent.path}/build/ios/archive/Runner.xcarchive/'
      'Products/Applications/Runner.app/Runner',
    );
    env = {
      'OPENCI_CACHE_URL': 'https://guest.example/event',
      'OPENCI_CACHE_TOKEN': 'test-token',
    };
    await helper.writeAsString(r'''#!/bin/sh
set -eu
test "$#" = 2 && test "$1" = release-v1
printf '%s' "$2" > request
exit "${STATUS:-0}"
''');
    expect((await Process.run('chmod', ['700', helper.path])).exitCode, 0);
  });
  tearDown(() => root.delete(recursive: true));

  Future<bool> invoke({
    WorkflowContext? context,
    FlutterVersion version = FlutterVersion.v3_50_3,
    MachineType machine = MachineType.macOsLatest,
    bool signed = true,
  }) => tryIosBuilder(
    OpenCI(
      workflowName: 'test',
      ciTriggers: const [],
      workspacePath: root.path,
      machine: machine,
      flutterVersion: version,
      context: context ?? pr,
    ),
    dir: 'app',
    buildNumber: '123',
    exportOptionsPlist: signed ? '/tmp/export options.plist' : null,
    bundleId: signed ? 'test.app' : null,
    executable: helper.path,
    environment: env,
  );

  group('iOS runner dispatch', () {
    test('passes only paths and build metadata to the helper', () async {
      expect(await invoke(), isTrue);
      expect(jsonDecode(await request.readAsString()), {
        'workspace': root.path,
        'flutterVersion': '3.50.3',
        'buildNumber': '123',
        'bundleId': 'test.app',
        'exportOptionsPlist': '/tmp/export options.plist',
      });
      expect(await invoke(signed: false), isTrue);
      final data = jsonDecode(await request.readAsString()) as Map;
      expect(data['bundleId'], isNull);
      expect(data['exportOptionsPlist'], isNull);
    });

    test('requires a macOS PR, a supported SDK and a cache session', () async {
      expect(await invoke(context: push), isFalse);
      expect(await invoke(machine: MachineType.linuxMedium), isFalse);
      expect(await invoke(version: FlutterVersion.v3_47_8), isFalse);
      env.clear();
      expect(await invoke(), isFalse);
      expect(await request.exists(), isFalse);
    });

    test('falls back only on absence or a preflight decline', () async {
      env['STATUS'] = '78';
      expect(await invoke(), isFalse);
      env['STATUS'] = '1';
      await expectLater(invoke(), throwsStateError);
      await helper.delete();
      expect(await invoke(), isFalse);
    });

    test(
      'declines unverified helpers without running the installed one',
      () async {
        final bytes = await helper.readAsBytes();
        final pin = 'f' * 64;
        env['OPENCI_CACHE_BACKEND'] = 'supabase';
        env['OPENCI_CACHE_URL'] = 'https://ci.example/functions/v1/build-cache';
        env['OPENCI_LIGHTNING_SHA256'] = pin;
        // Reject both a forged checksum and a valid checksum for another binary.
        for (final digest in [pin, sha256.convert(bytes).toString()]) {
          final result = await http.runWithClient(
            () => invoke(signed: false),
            () => MockClient(
              (_) async => http.Response.bytes(
                bytes,
                200,
                headers: {
                  'content-length': bytes.length.toString(),
                  'x-amz-meta-sha256': digest,
                },
              ),
            ),
          );
          expect(result, isFalse);
        }
        expect(await request.exists(), isFalse);
      },
    );
  });

  group('buildIosArchive', () {
    final calls = <String>[];
    late OpenCI workflow;
    var write = false;
    setUp(() {
      calls.clear();
      write = false;
      workflow = OpenCI(
        workflowName: 'test',
        ciTriggers: const [],
        workspacePath: root.path,
        currentWorkingDirectory: 'app',
        context: push,
        commandRunner: (command, {required workingDirectory}) async {
          calls.add(command);
          expect(workingDirectory, request.parent.path);
          if (write) {
            await runner.parent.create(recursive: true);
            await runner.writeAsString('new');
          }
        },
      );
    });

    test(
      'returns a fresh unsigned archive without signing credentials',
      () async {
        write = true;
        final path = await workflow.flutter.buildIosArchive(
          isLightning: true,
          buildNumber: '42',
        );
        expect(path, endsWith('app/build/ios/archive/Runner.xcarchive'));
        expect(
          calls.single,
          contains('flutter build ipa --release --no-codesign'),
        );
        expect(calls.single, contains('--build-number'));
        expect(calls.single, contains('42'));
      },
    );

    test(
      'forwards custom Dart defines to Flutter for an unsigned archive',
      () async {
        write = true;
        await workflow.flutter.buildIosArchive(
          isLightning: true,
          dartDefines: const {'PUBLIC_NAME': 'Test App'},
        );
        expect(calls.single, contains("--dart-define 'PUBLIC_NAME=Test App'"));
      },
    );

    test('rejects a missing or stale archive', () async {
      await expectLater(workflow.flutter.buildIosArchive(), throwsStateError);
      await runner.parent.create(recursive: true);
      await runner.writeAsString('stale');
      await expectLater(workflow.flutter.buildIosArchive(), throwsStateError);
    });
  });

  test('checks the fresh IPA after a successful delegation', () async {
    final ipa = File('${root.path}/Runner.ipa');
    Future<String> export(bool write) => buildSignedIpa(
      run: (command, {workingDirectory}) async {
        expect(command, isNot(contains('flutter build ipa')));
        final result = await Process.run('sh', ['-c', command]);
        expect(result.exitCode, 0);
      },
      arguments: [],
      exportOptionsPlistPath: '/tmp/export.plist',
      ipaDirectory: root.path,
      tryRunner: () async {
        if (write) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await ipa.writeAsString('new');
        }
        return true;
      },
    );
    expect(await export(true), ipa.path);
    await expectLater(export(false), throwsStateError);
  });
}
