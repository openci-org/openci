import 'dart:io';

import 'package:openci_workflow/openci_workflow.dart';

import '../generated/secrets.g.dart';

Future<void> main() async {
  final ci = await OpenCI.init(
    workflowName: 'ci: fork PR smoke',
    flutterVersion: FlutterVersion.v3_50_3,
    machine: MachineType.linuxMedium,
    ciTriggers: [ForkCITrigger.pullRequest(branch: 'test/fork-pr')],
  );

  final pr = ci.context;
  if (pr is! PullRequestContext) {
    throw StateError('Expected a pull request.');
  }
  checkForkEnvironment(Platform.environment);

  // A workflow deleted by the fork is untracked after the executor restores it.
  const workflow = 'openci/fork/smoke.dart';
  await ci.run('git show ${pr.baseSha}:$workflow | cmp -s - $workflow');
  stdout.writeln('Fork PR #${pr.number} passed at ${pr.headSha}.');
}

void checkForkEnvironment(Map<String, String> environment) {
  for (final key in [
    Secrets.dashboardPatrolEmail.key,
    Secrets.dashboardPatrolPassword.key,
    Secrets.firebaseHostingServiceAccountJsonBase64.key,
    Secrets.firebaseOptionsDartBase64.key,
    Secrets.firebaseServiceAccountJsonBase64.key,
    Secrets.googlePlayServiceAccountJsonBase64.key,
    Secrets.googleServicesJsonBase64.key,
    Secrets.googleServiceInfoPlistBase64.key,
    Secrets.keyPropertiesBase64.key,
    Secrets.openciGeneratedAscIssuerId.key,
    Secrets.openciGeneratedAscKeyId.key,
    Secrets.openciGeneratedIosCertificatePrivateKey.key,
    Secrets.openciGeneratedP8Base64.key,
    Secrets.pubDevServiceAccountJsonBase64.key,
    Secrets.shorebirdToken.key,
    Secrets.uploadKeystoreJksBase64.key,
    'OPENCI_CACHE_TOKEN',
    'OPENCI_CACHE_URL',
    'OPENCI_PR_COMMENT_TOKEN',
    'OPENCI_PR_COMMENT_URL',
  ]) {
    if (environment.containsKey(key)) {
      throw StateError('Unexpected environment variable $key.');
    }
  }
  for (final key in ['OPENCI_PR_QR_OUTPUT', 'OPENCI_FAD_PR_OUTPUT']) {
    if (environment[key]?.isNotEmpty ?? false) {
      throw StateError('Unexpected preview output $key.');
    }
  }
}
