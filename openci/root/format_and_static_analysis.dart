import 'package:openci_workflow/openci_workflow.dart';

Future<void> main() async {
  final ci = await OpenCI.init(
    workflowName: 'Dart Format Check & Static Analysis',
    machine: MachineType.linuxMedium,
    flutterVersion: FlutterVersion.v3_50_3,
    ciTriggers: [
      CITrigger.pullRequest(
        branch: '*',
        triggerPaths: [
          '**/*.dart',
          '**/analysis_options.yaml',
          '**/pubspec.yaml',
          '**/.gitignore',
          'pubspec.lock',
          '.fvmrc',
          '.fvm/fvm_config.json',
        ],
      ),
      CITrigger.push(
        branch: 'develop',
        triggerPaths: [
          '**/*.dart',
          '**/analysis_options.yaml',
          '**/pubspec.yaml',
          '**/.gitignore',
          'pubspec.lock',
          '.fvmrc',
          '.fvm/fvm_config.json',
        ],
      ),
    ],
  );

  await ci.dart.checkFormat();
  await ci.dart.analyze(fatalInfos: true);
}
