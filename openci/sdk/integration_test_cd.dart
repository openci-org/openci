import 'package:openci_workflow/openci_workflow.dart';

import '../generated/paths.g.dart';
import '../generated/secrets.g.dart';

Future<void> main() async {
  final ci = await OpenCI.init(
    workflowName: 'OpenCI Integration Test CD',
    machine: MachineType.linuxMedium,
    flutterVersion: FlutterVersion.v3_50_3,
    ciTriggers: [CITrigger.release()],
    currentWorkingDirectory: WorkspacePaths.root.packages.openciIntegrationTest,
  );

  await ci.pubDev.publish(
    serviceAccountJsonBase64: Secrets.pubDevServiceAccountJsonBase64.value,
    skipIfPublished: true,
  );
}
