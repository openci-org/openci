import 'dart:convert';
import 'dart:io';

import 'package:openci_workflow/openci_workflow.dart';

import '../../generated/secrets.g.dart';

Future<void> main() async {
  final openCI = await OpenCI.init(
    workflowName: 'ci/cd: website',
    flutterVersion: FlutterVersion.v3_50_3,
    machine: MachineType.linuxMedium,
    cancelPreviousRuns: true,
    ciTriggers: [
      CITrigger.pullRequest(
        branch: '*',
        triggerPaths: [
          'apps/website/**',
          'package.json',
          'package-lock.json',
          'vite.config.mts',
          '.node-version',
          'openci/apps/website/website_cicd.dart',
          'openci/generated/**',
          'supabase/functions/_shared/hosting_preview.ts',
          '**/pubspec.yaml',
          'pubspec.lock',
          '.fvmrc',
        ],
      ),
      CITrigger.push(
        branch: 'develop',
        triggerPaths: [
          'apps/website/**',
          'package.json',
          'package-lock.json',
          'vite.config.mts',
          '.node-version',
          'openci/apps/website/website_cicd.dart',
          'openci/generated/**',
          '**/pubspec.yaml',
          'pubspec.lock',
          '.fvmrc',
        ],
      ),
    ],
    currentWorkingDirectory: 'apps/website',
  );

  await _buildWebsite(openCI.workspacePath);
  switch (openCI.context) {
    case PullRequestContext(:final number):
      final preview = await openCI.firebaseHosting.deployPreview(
        siteId: 'openci-b1b91',
        channelId: 'pr-$number',
        expiresIn: const Duration(days: 7),
        firebaseConfigPath: 'firebase.json',
        serviceAccountJsonBase64:
            Secrets.firebaseHostingServiceAccountJsonBase64.value,
      );
      await openCI.pullRequest.postQrCode(
        url: preview.url,
        expiresAt: preview.expiresAt,
        lang: PostQrCodeLang.ja,
      );
    case PushContext(branch: 'develop'):
      await openCI.firebaseHosting.deploy(
        siteId: 'openci-b1b91',
        firebaseConfigPath: 'firebase.json',
        serviceAccountJsonBase64:
            Secrets.firebaseHostingServiceAccountJsonBase64.value,
      );
    case PushContext() || ReleaseContext() || LocalContext():
      break;
  }
}

Future<void> _buildWebsite(String root) async {
  final manifest = jsonDecode(await File('$root/package.json').readAsString());
  final npm = manifest['packageManager'] as String;
  if (!RegExp(r'^npm@\d+\.\d+\.\d+$').hasMatch(npm)) {
    throw StateError('Website CI requires a pinned npm version.');
  }
  for (final args in const [
    [
      'ci',
      '--workspace',
      'openci-website',
      '--workspace',
      'landing-page',
      '--include-workspace-root',
    ],
    ['run', 'build:hosting', '--workspace', 'openci-website'],
  ]) {
    final process = await Process.start(
      'npm',
      ['exec', '--yes', '--package=$npm', '--', 'npm', ...args],
      workingDirectory: root,
      mode: ProcessStartMode.inheritStdio,
      // Only the Dart deploy step needs the Hosting credential.
      includeParentEnvironment: false,
      environment: {
        for (final key in ['PATH', 'HOME', 'TMPDIR', 'LANG', 'CI'])
          key: ?Platform.environment[key],
      },
    );
    final code = await process.exitCode;
    if (code != 0) {
      throw ProcessException('npm', args, 'Website build failed', code);
    }
  }
}
