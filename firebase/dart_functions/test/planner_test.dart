import 'dart:convert';
import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import '../bin/planner.dart' show plan;

Map<String, String> file(String path, [String? source]) => {
  'path': path,
  'source': source ?? File('../../$path').readAsStringSync(),
};

Future<Response> request(
  List<Object> files, {
  String event = 'pull_request',
  String branch = 'develop',
  List<Object>? changes,
}) => plan(
  Request(
    'POST',
    Uri.parse('http://localhost/plan'),
    body: jsonEncode({
      'event': event,
      'branch': branch,
      'workflows': files,
      'changedFiles': changes,
    }),
  ),
);

void main() {
  test('selects actual OpenCI Linux workflows and marks path skips', () async {
    final response = await request(
      [
        file('openci/supabase/ci.dart'),
        file('openci/supabase/rls.dart'),
        file('openci/helper.dart', "void main() => throw 'never execute';"),
      ],
      changes: ['supabase/functions/github-webhook/index.ts'],
    );
    expect(response.statusCode, 200);
    expect(jsonDecode(await response.readAsString()), {
      'workflows': [
        for (final (path, name, skipped) in [
          ('ci', 'Edge Functions', false),
          ('rls', 'RLS', true),
        ])
          {
            'path': 'openci/supabase/$path.dart',
            'name': 'ci: Supabase $name',
            'machine': 'linux-medium',
            'flutterVersion': '3.50.3',
            'cancelPreviousRuns': true,
            'skipped': skipped,
          },
      ],
    });
  });

  test('SDK and queue changes run PR checks and skip previews', () async {
    const linux = [
      'apps/dashboard/android/apk.dart',
      'apps/dashboard/ci.dart',
      'apps/dashboard/integration_test/dashboard_e2e.dart',
      'apps/dashboard/test/goldens.dart',
      'apps/openci_cli/openci_cli_cicd.dart',
      'firebase/dart_functions/ci.dart',
      'firebase/functions/ci.dart',
      'packages/openci_integration_test/openci_integration_test_cicd.dart',
      'packages/openci_shared/openci_shared_cicd.dart',
      'packages/openci_workflow/openci_workflow_cicd.dart',
      'supabase/ci.dart',
      'supabase/rls.dart',
    ];
    const macos = [
      'apps/dashboard/ios/archive.dart',
      'apps/dashboard/macos/ci.dart',
    ];
    const previews = [
      'apps/dashboard/web/hosting.dart',
      'apps/website/website_cicd.dart',
    ];
    final response = await request(
      [
        for (final path in [...linux, ...macos, ...previews])
          file('openci/$path'),
        file('openci/apps/dashboard/fork_ci.dart'),
        file('openci/apps/dashboard/ios/testflight.dart'),
        file('openci/firebase/functions_cd.dart'),
      ],
      changes: [
        'packages/openci_workflow/lib/src/apksim.dart',
        'supabase/migrations/20261231160000_build_capacity.sql',
      ],
    );
    expect(response.statusCode, 200);
    final jobs = jsonDecode(await response.readAsString())['workflows'] as List;
    expect(
      jobs.map((job) => (job['path'], job['machine'], job['skipped'])),
      unorderedEquals([
        for (final path in linux) ('openci/$path', 'linux-medium', false),
        for (final path in macos) ('openci/$path', 'macos-latest', false),
        for (final path in previews) ('openci/$path', 'linux-medium', true),
      ]),
    );
  });

  test('honors branch, event and machine and runs on unknown diff', () async {
    const source = """
    void main() {
      OpenCI.init(
        workflowName: 'test',
        machine: MachineType.linuxLarge,
        cancelPreviousRuns: false,
        ciTriggers: [CITrigger.push(branch: 'main', triggerPaths:['lib/**'])],
      );
      throw 'never execute';
    }
    """;
    final files = [
      file('openci/test.dart', source),
      file('openci/mac.dart', source.replaceAll('linuxLarge', 'macOsLatest')),
    ];
    for (final result in [
      await request(files),
      await request(files, event: 'push'),
    ]) {
      expect(jsonDecode(await result.readAsString()), {
        'workflows': <Object>[],
      });
    }
    final result = await request(files, event: 'push', branch: 'main');
    expect(jsonDecode(await result.readAsString()), {
      'workflows': [
        for (final (path, machine) in [
          ('test', 'linux-large'),
          ('mac', 'macos-latest'),
        ])
          {
            'path': 'openci/$path.dart',
            'name': 'test',
            'machine': machine,
            'flutterVersion': null,
            'cancelPreviousRuns': false,
            'skipped': false,
          },
      ],
    });
  });

  test('selects the Dashboard macOS check for Orchard changes', () async {
    const path = 'openci/apps/dashboard/macos/ci.dart';
    final result = await request(
      [file(path)],
      changes: ['supabase/functions/_shared/orchard.ts'],
    );
    expect(jsonDecode(await result.readAsString()), {
      'workflows': [
        {
          'path': path,
          'name': 'ci: dashboard macos release checks',
          'machine': 'macos-latest',
          'flutterVersion': '3.50.3',
          'cancelPreviousRuns': true,
          'skipped': false,
        },
      ],
    });
  });

  test('plans Dashboard APK and iOS Archive together only on PRs', () async {
    const dashboard = 'openci/apps/dashboard';
    const builds = [
      ('$dashboard/android/apk.dart', 'android release apk', 'linux-medium'),
      ('$dashboard/ios/archive.dart', 'ios release archive', 'macos-latest'),
    ];
    final files = [for (final (path, _, _) in builds) file(path)];
    const ignored = [
      'supabase/config.toml',
      'openci/supabase/ci.dart',
      '.vscode/settings.json',
    ];
    for (final (changes, skipped) in [
      ([...ignored, 'apps/dashboard/lib/main.dart'], false),
      (ignored, true),
    ]) {
      final result = await request(files, changes: changes);
      expect(jsonDecode(await result.readAsString()), {
        'workflows': [
          for (final (path, name, machine) in builds)
            {
              'path': path,
              'name': 'ci: dashboard $name',
              'machine': machine,
              'flutterVersion': '3.50.3',
              'cancelPreviousRuns': true,
              'skipped': skipped,
            },
        ],
      });
    }
    final push = await request(files, event: 'push');
    expect(jsonDecode(await push.readAsString()), {'workflows': <Object>[]});
  });

  test('default macOS respects PR paths and empty triggers', () async {
    const trigger =
        "CITrigger.pullRequest(branch: '*', triggerPaths: ['lib/**'])";
    const source =
        """
    void main() {
      OpenCI.init(workflowName: 'mac', ciTriggers: [$trigger]);
      throw 'never execute';
    }
    """;
    final files = [
      file('openci/mac.dart', source),
      file('openci/disabled.dart', source.replaceFirst(trigger, '')),
    ];
    for (final (change, skipped) in [
      ('lib/app.dart', false),
      ('README.md', true),
    ]) {
      final result = await request(files, changes: [change]);
      expect(jsonDecode(await result.readAsString()), {
        'workflows': [
          {
            'path': 'openci/mac.dart',
            'name': 'mac',
            'machine': 'macos-latest',
            'flutterVersion': null,
            'cancelPreviousRuns': true,
            'skipped': skipped,
          },
        ],
      });
    }
  });

  test(
    'rejects ambiguous paths, malformed contents and excessive sizes',
    () async {
      final ci = file('openci/ci.dart', 'void main() {}');
      for (final files in [
        [ci, ci],
        [file('openci/../escape.dart', '')],
        [file('openci/generated/paths.g.dart', '')],
        [file('openci/ci.dart', 'x' * (256 * 1024 + 1))],
        [
          file(
            'openci/ci.dart',
            'void main() { OpenCI.init(machine: MachineType.unknown); }',
          ),
        ],
        [
          {'path': 'openci/ci.dart', 'source': 0},
        ],
      ]) {
        final response = await request(files);
        expect(response.statusCode, 400);
        expect(await response.readAsString(), isEmpty);
      }
      expect((await request([ci], changes: [1])).statusCode, 400);
      expect((await request([ci], event: 'fork_pull_request')).statusCode, 400);
      final huge = await request([
        file('openci/ci.dart', 'x' * (4 * 1024 * 1024)),
      ]);
      expect(huge.statusCode, 413);
    },
  );
}
