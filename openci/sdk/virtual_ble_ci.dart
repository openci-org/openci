import 'package:openci_workflow/openci_workflow.dart';
import 'package:openci_workflows/virtual_ble_checks.dart';

import '../generated/paths.g.dart';

Future<void> main() async {
  final ci = await OpenCI.init(
    workflowName: 'Virtual BLE iOS E2E',
    currentWorkingDirectory: WorkspacePaths.root.packages.openciWorkflow,
    flutterVersion: FlutterVersion.v3_47_8.value,
    ciTriggers: [],
  );
  await runVirtualBleChecks(ci);
}
