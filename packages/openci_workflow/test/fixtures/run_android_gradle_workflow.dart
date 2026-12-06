import 'package:openci_workflow/openci_workflow.dart';

Future<void> main(List<String> args) async {
  final ci = await OpenCI.init(
    workflowName: 'Gradle fixture',
    ciTriggers: [],
    machine: args.contains('mac')
        ? MachineType.macOsLatest
        : MachineType.linuxMedium,
    useProjectGradleHeap: args.contains('project'),
    currentWorkingDirectory: 'apps/default',
  );
  const app = 'apps/other app';
  if (args.contains('helpers')) {
    await ci.flutter.buildApk(dir: app);
    await ci.flutter.buildAab(dir: app);
    await ci.shorebird.releaseAndroid(dir: app, flutterVersion: .v3_47_8);
    await ci.shorebird.releaseAab(dir: app, flutterVersion: .v3_47_8);
    await ci.patrol.prepareApk(dir: app, stopGradleDaemon: false);
    await ci.patrol.test(dir: app, device: 'emulator-5554');
    await ci.patrol.testWithoutBuilding(dir: app, device: 'emulator-5554');
    await ci.run('probe plain', workingDirectory: app);
  }
  await ci.run('probe custom', workingDirectory: app, androidBuild: true);
}
