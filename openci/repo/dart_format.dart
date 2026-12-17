import 'package:openci_workflow/openci_workflow.dart';

Future<void> main() async {
  final openCI = await OpenCI.init(
    workflowName: 'Dart Format Check',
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

  // SQL Connect rewrites the SDK on startup, undoing any formatting.
  await openCI.run(
    "bash -o pipefail -c '"
    'git ls-files --cached --others --exclude-standard -z -- "*.dart" '
    '":(exclude)apps/dashboard/lib/generated/**" | '
    "xargs -0 -r dart format --output=none --set-exit-if-changed --'",
  );
}
