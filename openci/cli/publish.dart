import 'package:openci_workflow/openci_workflow.dart';

import '../generated/paths.g.dart';
import '../generated/secrets.g.dart';

Future<void> main() async {
  final ci = await OpenCI.init(
    workflowName: 'OpenCI CLI CD',
    flutterVersion: FlutterVersion.v3_47_8,
    ciTriggers: [
      CITrigger.push(
        branch: 'develop',
        triggerPaths: [
          'apps/openci_cli/pubspec.yaml',
          'apps/openci_cli/CHANGELOG.md',
          'openci/cli/publish.dart',
        ],
      ),
    ],
    currentWorkingDirectory: WorkspacePaths.root.apps.openciCli,
  );

  await ci.dart.analyze();
  await ci.dart.test();
  await ci.dart.publishToPubDev(
    serviceAccountJsonBase64: Secrets.pubDevServiceAccountJsonBase64.value,
    skipIfPublished: true,
  );
}
