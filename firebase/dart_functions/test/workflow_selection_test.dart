import 'dart:io';

import 'package:openci_dart_functions/src/github_webhook_payload.dart';
import 'package:openci_dart_functions/src/github_workflows.dart'
    show isWorkflowSourcePath;
import 'package:openci_dart_functions/src/open_ci_parser.dart';
import 'package:openci_dart_functions/src/plan_jobs.dart';
import 'package:openci_shared/openci_shared.dart';
import 'package:test/test.dart';

const event = GitHubWebhookPayload(
  installationId: 1,
  eventType: 'pull_request',
  owner: 'org',
  repo: 'app',
  commitSha: 'head',
  branch: 'feature',
  triggerBranch: 'develop',
  triggerType: 'pull_request',
);

ParsedWorkflow workflow(String name, List<ParsedCITrigger> triggers) =>
    ParsedWorkflow(
      workflowName: name,
      workflowFileName: '$name.dart',
      ciTriggers: triggers,
    );
ParsedCITrigger trigger(
  List<String>? patterns, {
  String type = 'pullRequest',
  String branch = '*',
}) => ParsedCITrigger(type: type, branch: branch, paths: patterns);

WorkflowPlan plan(List<ParsedWorkflow> workflows, ChangedFilesResult? files) =>
    planJobs(
      event: event,
      teamId: 'team',
      workflows: workflows,
      changedFiles: files,
    );
ChangedFilesResult diff(List<String> paths) => ChangedFilesResult(
  paths: paths,
  isComplete: true,
  headSha: 'head',
  baseSha: 'base',
);

void main() {
  test('event AND branch AND paths; only applicable triggers are ORed', () {
    final result = plan([
      workflow('run', [
        trigger(['apps/**']),
        trigger(['pubspec.lock']),
      ]),
      workflow('skip', [
        trigger(['website/**']),
        trigger(null, type: 'push'),
      ]),
      workflow('unmatched', [trigger(null, branch: 'release')]),
    ], diff(['pubspec.lock']));
    expect(result.jobs.map((job) => job.workflowName), ['run']);
    expect(result.skipped.map((w) => w.workflowName), ['skip']);
  });
  test(
    'an unfiltered applicable trigger runs once without changed-file lookup',
    () {
      final workflows = [
        workflow('run', [
          trigger(['apps/**']),
          trigger(null),
        ]),
      ];
      expect(needsChangedFiles(workflows, event), isFalse);
      expect(plan(workflows, diff([])).jobs, hasLength(1));
    },
  );
  test('a complete empty diff skips only filtered workflows', () {
    final result = plan([
      workflow('skip', [
        trigger(['**']),
      ]),
      workflow('run', [trigger(null)]),
    ], diff([]));
    expect(result.jobs, hasLength(1));
    expect(result.skipped, hasLength(1));
  });
  test('incomplete and wrong-revision data cannot skip CI', () {
    final workflows = [
      workflow('run', [
        trigger(['apps/**']),
      ]),
    ];
    for (final files in [
      null,
      const ChangedFilesResult(
        paths: [],
        isComplete: false,
        reason: 'github_timeout',
      ),
      const ChangedFilesResult(
        paths: [],
        isComplete: true,
        headSha: 'different',
      ),
    ]) {
      final result = plan(workflows, files);
      expect(result.jobs, hasLength(1));
      expect(result.skipped, isEmpty);
      expect(result.pathFilterReason, isNotNull);
    }
  });

  final workflowDirectory = Directory('../../openci').absolute;
  final definitions = workflowDirectory
      .listSync(recursive: true, followLinks: false)
      .whereType<File>()
      .map(
        (file) => (
          file: file,
          path: file.uri.path.substring(workflowDirectory.uri.path.length),
        ),
      )
      .where((source) => isWorkflowSourcePath(source.path))
      .map(
        (source) =>
            parseOpenCIWorkflow(source.file.readAsStringSync(), source.path),
      )
      .whereType<ParsedWorkflow>()
      .toList();
  final pullRequestDefinitions = definitions
      .where(
        (definition) =>
            definition.matches(eventType: 'pull_request', branch: 'develop'),
      )
      .toList();

  for (final (name, platform) in [
    ('Dashboard iOS Patch', 'ios'),
    ('Dashboard Android Patch', 'android'),
  ]) {
    test('$name checks matching PRs and develop pushes', () {
      final workflow = definitions.singleWhere((w) => w.workflowName == name);
      final push = workflow.ciTriggers.singleWhere((t) => t.type == 'push');
      final pullRequest = workflow.ciTriggers.singleWhere(
        (t) => t.type == 'pullRequest',
      );
      expect(workflow.cancelPreviousRuns, isTrue);
      expect(push.matches(eventType: 'push', branch: 'develop'), isTrue);
      expect(workflow.matches(eventType: 'push', branch: 'feature'), isFalse);
      expect(workflow.matches(eventType: 'release', branch: 'v2.5.1'), isFalse);
      for (final base in ['develop', 'feature']) {
        expect(
          pullRequest.matches(eventType: 'pull_request', branch: base),
          isTrue,
        );
      }
      expect(pullRequest.paths, push.paths);
      for (final path in [
        'apps/dashboard/lib/main.dart',
        'apps/dashboard/pubspec.yaml',
        'packages/openci_shared/pubspec.yaml',
        'openci/${workflow.workflowFileName}',
        'openci/lib/dashboard_patch_mode.dart',
        'apps/dashboard/shorebird.yaml',
        'pubspec.yaml',
        'pubspec.lock',
      ]) {
        expect(pullRequest.matchesChangedFiles([path]), isTrue, reason: path);
      }
      for (final directory in ['ios', 'android', 'macos', 'web']) {
        final path = 'apps/dashboard/$directory/file';
        expect(
          pullRequest.matchesChangedFiles([path]),
          directory == platform,
          reason: path,
        );
      }
      expect(
        pullRequest.matchesChangedFiles([
          'apps/dashboard/tool/configure_google_sign_in.dart',
        ]),
        platform == 'ios',
      );
      expect(
        pullRequest.matchesChangedFiles([
          'README.md',
          'apps/openci_cli/pubspec.yaml',
        ]),
        isFalse,
      );
    });
  }

  test('website source runs only Website CI', () {
    final result = plan(
      definitions,
      diff(['apps/website/src/components/Pricing.astro']),
    );
    expect(result.jobs.map((job) => job.workflowName), ['Website CI']);
    expect(result.skipped, hasLength(pullRequestDefinitions.length - 1));
  });
  test(
    'dashboard web assets and Hosting configuration select its own workflow',
    () {
      final dashboard = definitions.singleWhere(
        (w) => w.workflowName == 'Dashboard Web Hosting',
      );
      expect(dashboard.cancelPreviousRuns, isTrue);
      for (final trigger in dashboard.ciTriggers) {
        expect(
          trigger.matchesChangedFiles(['apps/dashboard/web/index.html']),
          isTrue,
        );
        expect(trigger.matchesChangedFiles(['firebase/firebase.json']), isTrue);
        expect(
          trigger.matchesChangedFiles(['apps/website/src/pages/index.astro']),
          isFalse,
        );
      }
      expect(
        dashboard.matches(eventType: 'pull_request', branch: 'release'),
        isTrue,
      );
      expect(dashboard.matches(eventType: 'push', branch: 'feature'), isFalse);
      expect(dashboard.matches(eventType: 'push', branch: 'develop'), isTrue);
    },
  );
  test('docs-only changes allocate no build jobs', () {
    expect(plan(definitions, diff(['README.md'])).jobs, isEmpty);
    expect(
      plan(definitions, diff(['README.md'])).skipped,
      hasLength(pullRequestDefinitions.length),
    );
  });
  test('Dashboard iOS Patrol checks PRs and matching develop pushes', () {
    final patrol = definitions.singleWhere(
      (workflow) => workflow.workflowName == 'Dashboard iOS Patrol',
    );
    final pullRequest = patrol.ciTriggers.singleWhere(
      (trigger) => trigger.type == 'pullRequest',
    );
    final push = patrol.ciTriggers.singleWhere(
      (trigger) => trigger.type == 'push',
    );
    expect(patrol.cancelPreviousRuns, isTrue);
    expect(
      patrol.matches(eventType: 'pull_request', branch: 'release'),
      isTrue,
    );
    expect(push.matches(eventType: 'push', branch: 'develop'), isTrue);
    expect(push.matches(eventType: 'push', branch: 'feature'), isFalse);
    expect(push.paths, pullRequest.paths);
    for (final path in [
      'apps/dashboard/lib/main.dart',
      'packages/openci_workflow/lib/openci_workflow.dart',
      'openci/dashboard/ios/patrol.dart',
      'pubspec.lock',
    ]) {
      expect(push.matchesChangedFiles([path]), isTrue, reason: path);
    }
    for (final path in ['README.md', 'apps/website/src/pages/index.astro']) {
      expect(push.matchesChangedFiles([path]), isFalse, reason: path);
    }
  });
  test('shared model changes also run their Dart Functions consumer', () {
    final result = plan(
      definitions,
      diff(['packages/openci_shared/lib/openci_shared.dart']),
    );
    expect(result.jobs.map((j) => j.workflowName).toSet(), {
      'OpenCI Shared CI',
      'Dart Functions CI',
      'Dart Format Check',
      'macOS release checks',
      'Dashboard Linux Goldens',
      'Dashboard Web Hosting',
      'Dashboard iOS Patrol',
      'Dashboard Android Patch',
      'Dashboard iOS Patch',
    });
  });
  test('runtime SDK changes also run the simulator integration', () {
    final result = plan(
      definitions,
      diff(['packages/openci_workflow/lib/openci_workflow.dart']),
    );
    expect(result.jobs.map((job) => job.workflowName).toSet(), {
      'Firebase Functions CI',
      'Dart Functions CI',
      'OpenCI Shared CI',
      'OpenCI Workflow CI',
      'Workflow Scripts CI',
      'Dart Format Check',
      'Dashboard iOS Patrol',
      'Dashboard Android Patch',
      'Dashboard iOS Patch',
      'Virtual BLE iOS E2E',
    });
  });
  test('virtual BLE example and simulator checks run on PRs and develop', () {
    final ci = definitions.singleWhere(
      (w) => w.workflowName == 'Virtual BLE iOS E2E',
    );
    expect(ci.matches(eventType: 'pull_request', branch: 'feature'), isTrue);
    expect(ci.matches(eventType: 'push', branch: 'develop'), isTrue);
    expect(ci.matches(eventType: 'push', branch: 'feature'), isFalse);
    for (final trigger in ci.ciTriggers) {
      for (final path in [
        'packages/openci_virtual_ble/example/lib/main.dart',
        'packages/openci_workflow/lib/src/virtual_ble/bumble_peer.py',
        'packages/openci_workflow/integration_test/virtual_ble_test.dart',
        'openci/lib/virtual_ble_checks.dart',
        'openci/sdk/workflow_cd.dart',
        'pubspec.lock',
      ]) {
        expect(trigger.matchesChangedFiles([path]), isTrue, reason: path);
      }
      expect(
        trigger.matchesChangedFiles(['apps/website/src/index.astro']),
        isFalse,
      );
    }
  });
  test('workspace resolution changes run all PR workflows', () {
    for (final path in ['pubspec.lock', 'apps/dashboard/pubspec.yaml']) {
      expect(
        plan(definitions, diff([path])).jobs,
        hasLength(pullRequestDefinitions.length),
        reason: path,
      );
    }
  });
  test('macOS publication runs only on develop pushes', () {
    final cd = definitions.singleWhere(
      (definition) => definition.workflowName == 'Dashboard macOS CD',
    );
    expect(cd.cancelPreviousRuns, isFalse);
    expect(cd.matches(eventType: 'pull_request', branch: 'develop'), isFalse);
    expect(cd.matches(eventType: 'push', branch: 'feature'), isFalse);
    expect(cd.matches(eventType: 'push', branch: 'develop'), isTrue);
    expect(cd.ciTriggers.single.matchesChangedFiles(['README.md']), isFalse);
    expect(
      cd.ciTriggers.single.matchesChangedFiles([
        'apps/dashboard/lib/main.dart',
      ]),
      isTrue,
    );
  });
  test('macOS release checks never run on deployment pushes', () {
    final ci = definitions.singleWhere(
      (definition) => definition.workflowName == 'macOS release checks',
    );
    expect(ci.cancelPreviousRuns, isTrue);
    expect(ci.matches(eventType: 'pull_request', branch: 'develop'), isTrue);
    expect(ci.matches(eventType: 'push', branch: 'develop'), isFalse);
  });
  test('macOS release checks cover dashboard and release build inputs', () {
    for (final path in [
      'apps/dashboard/lib/main.dart',
      'apps/dashboard/macos/Runner/Info.plist',
      'apps/dashboard/shorebird.yaml',
      'apps/dashboard/pubspec.yaml',
      'packages/macos_updater/macos/Classes/MacosUpdaterPlugin.swift',
      'packages/openci_shared/lib/openci_shared.dart',
      'openci/dashboard/macos/publish.dart',
      'openci/dashboard/macos/ci.dart',
      'openci/lib/macos_release_publisher.dart',
      'openci/tool/release_macos.dart',
      'openci/pubspec.yaml',
      'pubspec.yaml',
      'pubspec.lock',
      '.fvmrc',
    ]) {
      expect(
        plan(definitions, diff([path])).jobs.map((job) => job.workflowName),
        contains('macOS release checks'),
        reason: path,
      );
    }
  });
  test('workflow changes are checked without building the macOS app', () {
    for (final path in [
      'openci/generated/paths.g.dart',
      'openci/generated/secrets.g.dart',
      'openci/sdk/workflow_cd.dart',
      'openci/repo/workflow_scripts_ci.dart',
      'openci/lib/dashboard_store_build_number.dart',
      'openci/test/macos_release_publisher_test.dart',
      'openci/tool/with_node.sh',
      'packages/openci_workflow/lib/openci_workflow.dart',
      'packages/openci_workflow/pubspec.yaml',
      'apps/openci_cli/pubspec.yaml',
      'analysis_options.yaml',
    ]) {
      final names = plan(
        definitions,
        diff([path]),
      ).jobs.map((job) => job.workflowName);
      expect(names, contains('Workflow Scripts CI'), reason: path);
      expect(names, isNot(contains('macOS release checks')), reason: path);
    }
  });
  test('workflow checks run on PRs and develop pushes', () {
    final ci = definitions.singleWhere(
      (definition) => definition.workflowName == 'Workflow Scripts CI',
    );
    expect(ci.cancelPreviousRuns, isTrue);
    expect(ci.matches(eventType: 'pull_request', branch: 'release'), isTrue);
    expect(ci.matches(eventType: 'push', branch: 'feature'), isFalse);
    expect(ci.matches(eventType: 'push', branch: 'develop'), isTrue);
    for (final trigger in ci.ciTriggers) {
      for (final path in [
        'openci/generated/paths.g.dart',
        'openci/generated/secrets.g.dart',
        'packages/openci_workflow/lib/openci_workflow.dart',
        'pubspec.lock',
      ]) {
        expect(trigger.matchesChangedFiles([path]), isTrue, reason: path);
      }
      for (final path in ['README.md', 'apps/dashboard/lib/main.dart']) {
        expect(trigger.matchesChangedFiles([path]), isFalse, reason: path);
      }
    }
  });
  for (final name in [
    'Dashboard TestFlight IPA',
    'Dashboard Google Play AAB',
    'Firebase SQL Connect and Functions CD',
  ]) {
    test('$name runs only for published releases', () {
      final workflow = definitions.singleWhere((w) => w.workflowName == name);
      final trigger = workflow.ciTriggers.single;
      expect(trigger.matches(eventType: 'release', branch: 'v2.6.0'), isTrue);
      expect(
        trigger.matches(eventType: 'release', branch: 'v2.6.0-rc.1'),
        isTrue,
      );
      expect(trigger.matches(eventType: 'push', branch: 'develop'), isFalse);
      expect(
        trigger.matches(eventType: 'push', branch: 'refs/tags/v2.6.0'),
        isFalse,
      );
      expect(
        trigger.matches(eventType: 'pull_request', branch: 'develop'),
        isFalse,
      );
    });
  }
  test('Node runtime changes run all Node workflows', () {
    final result = plan(definitions, diff(['.node-version']));
    expect(result.jobs.map((j) => j.workflowName).toSet(), {
      'Website CI',
      'Firebase Functions CI',
      'Dashboard Web Hosting',
    });
  });
  test('Functions source and inputs select Firebase Functions CI', () {
    for (final path in [
      'firebase/functions/executor/github.ts',
      'firebase/functions/test/vitest/pull_request_checkout.test.ts',
      'firebase/generated/dispatch-admin/index.d.ts',
      'firebase/scripts/ci.sh',
      'firebase/healthcheck.ts',
      'firebase/package.json',
      'firebase/tsconfig.functions.json',
    ]) {
      expect(
        plan(definitions, diff([path])).jobs.map((job) => job.workflowName),
        ['Firebase Functions CI'],
        reason: path,
      );
    }
  });
  test('root npm inputs run Website and Firebase Functions CI', () {
    for (final path in [
      'package.json',
      'package-lock.json',
      'vite.config.mts',
    ]) {
      expect(
        plan(
          definitions,
          diff([path]),
        ).jobs.map((job) => job.workflowName).toSet(),
        {'Website CI', 'Firebase Functions CI'},
        reason: path,
      );
    }
  });
  test('Firebase Functions CI also checks pushes to develop', () {
    final functions = definitions.singleWhere(
      (workflow) => workflow.workflowName == 'Firebase Functions CI',
    );
    final push = functions.ciTriggers.singleWhere(
      (trigger) => trigger.type == 'push',
    );
    expect(functions.cancelPreviousRuns, isTrue);
    expect(push.matches(eventType: 'push', branch: 'develop'), isTrue);
    expect(push.matches(eventType: 'push', branch: 'feature'), isFalse);
    expect(
      push.matchesChangedFiles(['firebase/functions/executor/github.ts']),
      isTrue,
    );
  });
}
