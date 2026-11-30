import 'package:openci_workflow/openci_workflow.dart';

import '../generated/paths.g.dart';

Future<void> main() async {
  final ci = await OpenCI.init(
    workflowName: 'Patrol Android BLE Pairing',
    machine: MachineType.linuxLarge,
    currentWorkingDirectory: WorkspacePaths.root.examples.blePairing,
    flutterVersion: FlutterVersion.v3_47_8.value,
    cancelPreviousRuns: true,
    ciTriggers: [
      CITrigger.pullRequest(
        branch: '*',
        paths: [
          'examples/ble_pairing/**',
          'openci/sdk/ble_pairing_vetu.dart',
          '**/pubspec.yaml',
          'pubspec.yaml',
          'pubspec.lock',
        ],
      ),
    ],
  );
  await ci.run('bash tool/run_pairing.sh patrol');
}
