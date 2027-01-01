import 'package:openci_workflow/openci_workflow.dart';

import '../../../generated/paths.g.dart';
import '../../../generated/secrets.g.dart';
import '../release_profile.dart';

Future<void> main() async {
  final ci = await OpenCI.init(
    workflowName: 'ci/cd: dashboard web hosting',
    machine: MachineType.linuxMedium,
    flutterVersion: FlutterVersion.v3_50_3,
    cancelPreviousRuns: true,
    ciTriggers: [
      CITrigger.pullRequest(
        branch: '*',
        triggerPaths: [
          'apps/dashboard/lib/**',
          'apps/dashboard/web/**',
          'apps/dashboard/assets/**',
          'apps/dashboard/shorebird.yaml',
          'firebase/firebase.json',
          'firebase/.firebaserc',
          'packages/openci_shared/**',
          'openci/apps/dashboard/web/hosting.dart',
          'openci/apps/dashboard/release_profile.dart',
          'openci/generated/**',
          'supabase/functions/_shared/hosting_preview.ts',
          '**/pubspec.yaml',
          'pubspec.lock',
          '.node-version',
        ],
      ),
      CITrigger.push(
        branch: 'develop',
        triggerPaths: [
          'apps/dashboard/lib/**',
          'apps/dashboard/web/**',
          'apps/dashboard/assets/**',
          'apps/dashboard/shorebird.yaml',
          'firebase/firebase.json',
          'firebase/.firebaserc',
          'packages/openci_shared/**',
          'openci/apps/dashboard/web/hosting.dart',
          'openci/apps/dashboard/release_profile.dart',
          'openci/generated/**',
          '**/pubspec.yaml',
          'pubspec.lock',
          '.node-version',
        ],
      ),
    ],
    currentWorkingDirectory: 'apps/dashboard',
  );

  await ci.placeFileFromBase64(
    dir: WorkspacePaths.root.apps.dashboard.lib,
    fileName: 'firebase_options.dart',
    base64Content: Secrets.firebaseOptionsDartBase64.value,
  );
  await ci.flutter.buildWeb(
    dartDefines: dashboardRelease.defines,
    wasm: true,
    noPub: true,
  );
  switch (ci.context) {
    case PullRequestContext(:final number):
      final preview = await ci.firebaseHosting.deployPreview(
        siteId: 'dashboard-openci',
        channelId: 'pr-$number',
        expiresIn: const Duration(days: 7),
        firebaseConfigPath: '../../firebase/firebase.json',
        publicDirectory: 'build/web',
        serviceAccountJsonBase64:
            Secrets.firebaseHostingServiceAccountJsonBase64.value,
      );
      await ci.pullRequest.postQrCode(
        url: preview.url,
        expiresAt: preview.expiresAt,
        lang: PostQrCodeLang.ja,
      );
    case PushContext(branch: 'develop'):
      await ci.firebaseHosting.deploy(
        siteId: 'dashboard-openci',
        firebaseConfigPath: '../../firebase/firebase.json',
        publicDirectory: 'build/web',
        serviceAccountJsonBase64:
            Secrets.firebaseHostingServiceAccountJsonBase64.value,
      );
    case PushContext() || ReleaseContext() || LocalContext():
      break;
  }
}
