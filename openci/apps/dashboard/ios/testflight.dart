import 'package:openci_workflow/openci_workflow.dart';

import '../../../generated/bundle_ids.g.dart';
import '../../../generated/paths.g.dart';
import '../../../generated/secrets.g.dart';
import '../release_profile.dart';

Future<void> main() async {
  final dashboard = WorkspacePaths.root.apps.dashboard;
  final ci = await OpenCI.init(
    workflowName: 'cd: dashboard ios testflight',
    flutterVersion: FlutterVersion.v3_50_3,
    ciTriggers: [CITrigger.release()],
    currentWorkingDirectory: dashboard,
  );

  if (Secrets.shorebirdToken.value.trim().isEmpty) {
    throw StateError('SHOREBIRD_TOKEN is empty.');
  }

  await ci.placeFileFromBase64(
    dir: dashboard.lib,
    fileName: 'firebase_options.dart',
    base64Content: Secrets.firebaseOptionsDartBase64.value,
  );
  await ci.placeFileFromBase64(
    dir: dashboard.ios.runner,
    fileName: 'GoogleService-Info.plist',
    base64Content: Secrets.googleServiceInfoPlistBase64.value,
  );

  final ascKeys = AppStoreConnectKeys(
    issuerId: Secrets.openciGeneratedAscIssuerId.value,
    keyId: Secrets.openciGeneratedAscKeyId.value,
    privateKeyBase64: Secrets.openciGeneratedP8Base64.value,
  );
  final ipaPath = await ci.shorebird.releaseIos(
    dartDefines: dashboardRelease.defines,
    bundleId: BundleIds.org.openci.dashboard.prod,
    flutterVersion: ci.flutterVersion!,
    distributionMethod: IosDistributionMethod.appStore,
    ascKeys: ascKeys,
    certificatePrivateKey:
        Secrets.openciGeneratedIosCertificatePrivateKey.value,
    buildNumber: ci.runNumber.toString(),
  );
  await ci.flutter.deployIpaToTestFlight(ipaPath: ipaPath, ascKeys: ascKeys);
}
