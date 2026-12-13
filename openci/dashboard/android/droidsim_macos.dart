import 'package:openci_workflow/openci_workflow.dart';

import '../../generated/paths.g.dart';
import 'droidsim.dart' show runDroidSim;

Future<void> main() async {
  final ci = await OpenCI.init(
    workflowName: 'Dashboard DroidSim macOS',
    machine: MachineType.macOsLatest,
    flutterVersion: FlutterVersion.v3_50_3,
    currentWorkingDirectory: WorkspacePaths.root.apps.dashboard,
    ciTriggers: [
      CITrigger.push(
        branch: 'experiment/dashboard-droidsim-linux',
        triggerPaths: ['openci/dashboard/android/droidsim_macos.dart'],
      ),
    ],
  );
  await runDroidSim(ci);
}
