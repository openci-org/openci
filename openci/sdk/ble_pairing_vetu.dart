import 'package:openci_workflow/openci_workflow.dart';

Future<void> main() async {
  final ci = await OpenCI.init(
    workflowName: 'Patrol Android BLE Pairing',
    machine: MachineType.linuxLarge,
    flutterVersion: FlutterVersion.v3_47_8.value,
    cancelPreviousRuns: true,
    ciTriggers: [
      CITrigger.pullRequest(
        branch: '*',
        paths: ['examples/ble_pairing/**', 'openci/sdk/ble_pairing_vetu.dart'],
      ),
    ],
  );
  await ci.run('bash examples/ble_pairing/tool/run_pairing.sh patrol');
}
