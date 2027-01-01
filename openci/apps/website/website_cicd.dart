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

  await openCI.run('bash scripts/ci.sh');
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
