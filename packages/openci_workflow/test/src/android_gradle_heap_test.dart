import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

typedef _Call = ({String tool, List<String> jvmArgs});

void main() {
  late Directory work;
  late File projectProperties;
  late File userProperties;
  late File calls;
  late String bin;
  late String fixture;
  late String packages;

  setUpAll(() async {
    packages = (await Isolate.packageConfig)!.toFilePath();
    final lib = await Isolate.resolvePackageUri(
      Uri.parse('package:openci_workflow/openci_workflow.dart'),
    );
    fixture = lib!
        .resolve('../test/fixtures/run_android_gradle_workflow.dart')
        .toFilePath();
  });

  setUp(() async {
    work = await Directory.systemTemp.createTemp("openci gradle's test ");
    addTearDown(() => work.delete(recursive: true));
    final app = Directory(p.join(work.path, 'apps', 'other app', 'android'));
    await app.create(recursive: true);
    await File(p.join(app.parent.path, 'shorebird.yaml')).create();
    projectProperties = File(p.join(app.path, 'gradle.properties'));
    userProperties = File(
      p.join(work.path, 'gradle home', 'gradle.properties'),
    );
    await userProperties.parent.create();
    calls = File(p.join(work.path, 'calls'));
    bin = (await Directory(p.join(work.path, 'bin')).create()).path;
    final probe = File(p.join(bin, 'probe'));
    await probe.writeAsString(r'''#!/usr/bin/env python3
import json, os, pathlib, shlex, sys
options = shlex.split(os.environ.get("GRADLE_OPTS", ""))
files = [pathlib.Path(arg[1:]) for arg in options if arg.startswith("@")]
jvm = [opt for opt in options if opt.startswith("-Dorg.gradle.jvmargs=")]
for file in files:
    jvm.extend(shlex.split(file.read_text()))
tool = pathlib.Path(sys.argv[0]).name
with open(os.environ["PROBE_CALLS"], "a") as out:
    print(json.dumps({"tool": tool, "jvm": jvm, "launcher": options}), file=out)
if tool == "shorebird":
    for name in ("flutter-apk/app-release.apk", "bundle/release/app-release.aab"):
        artifact = pathlib.Path("build/app/outputs", name)
        artifact.parent.mkdir(parents=True, exist_ok=True)
        artifact.write_bytes(b"fixture")
sys.exit(int(os.environ.get("PROBE_EXIT", "0")))
''');
    await Process.run('chmod', ['+x', probe.path]);
    for (final name in ['flutter', 'shorebird', 'dart']) {
      await Link(p.join(bin, name)).create(probe.path);
    }
  });

  Future<List<_Call>> run(
    List<String> args, {
    bool hosted = true,
    int exitCode = 0,
  }) async {
    if (await calls.exists()) await calls.delete();
    final env = {...Platform.environment}
      ..remove('OPENCI_RUN_ID')
      ..remove('GRADLE_HOME');
    final result = await Process.run(
      Platform.resolvedExecutable,
      ['--packages=$packages', fixture, ...args],
      workingDirectory: work.path,
      includeParentEnvironment: false,
      environment: {
        ...env,
        if (hosted) 'OPENCI_RUN_ID': 'fixture',
        'GRADLE_USER_HOME': userProperties.parent.path,
        'GRADLE_OPTS': '-Dfixture.launcher=keep',
        'TMPDIR': work.path,
        'SHOREBIRD_TOKEN': 'fixture',
        'PATH': '$bin:${env['PATH']}',
        'PROBE_CALLS': calls.path,
        'PROBE_EXIT': '$exitCode',
      },
    );
    expect(
      result.exitCode,
      exitCode,
      reason: '${result.stdout}\n${result.stderr}',
    );
    expect(
      '${result.stdout}\n${result.stderr}',
      isNot(contains('private.test.value')),
    );
    return (await calls.readAsLines()).map((line) {
      final row = jsonDecode(line) as Map<String, dynamic>;
      final options = (row['launcher'] as List).cast<String>();
      expect(options, contains('-Dfixture.launcher=keep'));
      for (final arg in options.where((arg) => arg.startsWith('@'))) {
        expect(File(arg.substring(1)).existsSync(), isFalse);
      }
      return (
        tool: row['tool'] as String,
        jvmArgs: (row['jvm'] as List).cast<String>(),
      );
    }).toList();
  }

  test(
    'Android helpers use the project directory and preserve JVM options',
    () async {
      const initial =
          'org.gradle.jvmargs: -Xmx8G \\\n  -Dfixture="private.test.value with spaces" -XX:+HeapDumpOnOutOfMemoryError\n';
      await projectProperties.writeAsString(initial);
      final rows = await run(['helpers']);
      expect(rows.map((row) => row.tool), [
        'flutter',
        'flutter',
        'shorebird',
        'shorebird',
        'dart',
        'dart',
        'dart',
        'probe',
        'probe',
      ]);
      for (final row in [...rows.take(6), rows.last]) {
        final option = row.jvmArgs.single;
        expect(option, contains('-Dfixture="private.test.value with spaces"'));
        expect(option, contains('-XX:+HeapDumpOnOutOfMemoryError'));
        expect(option, endsWith(' -Xmx3g'));
      }
      expect(rows[6].jvmArgs, isEmpty); // Test previously built APKs.
      expect(rows[7].jvmArgs, isEmpty); // Plain shell command.
      expect(await projectProperties.readAsString(), initial);
      expect(await userProperties.exists(), isFalse);
    },
  );

  test(
    'honors user property precedence and cleans up on build failure',
    () async {
      await projectProperties.writeAsString(
        'org.gradle.jvmargs=-Xmx8g -Dproject=true\n',
      );
      const user = 'org.gradle.jvmargs=-Xms4096m -Xms128m -Xmx7g -Duser=true\n';
      await userProperties.writeAsString(user);
      final row = (await run([], exitCode: 17)).single;
      expect(
        row.jvmArgs.single,
        equals(
          '-Dorg.gradle.jvmargs=-Xms3g -Xms128m -Xmx7g -Duser=true -Xmx3g',
        ),
      );
      expect(await userProperties.readAsString(), user);
    },
  );

  test('defaults only on hosted Linux Medium Android builds', () async {
    expect((await run([])).single.jvmArgs, ['-Dorg.gradle.jvmargs=-Xmx3g']);
    expect((await run(['project'])).single.jvmArgs, isEmpty);
    expect((await run(['mac'])).single.jvmArgs, isEmpty);
    expect((await run([], hosted: false)).single.jvmArgs, isEmpty);
  });
}
