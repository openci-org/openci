import 'dart:convert';
import 'dart:io';

import 'package:openci_workflow/openci_workflow.dart';

Future<void> main() async {
  final ci = await OpenCI.init(
    workflowName: 'ci: Firebase Functions(nodejs)',
    flutterVersion: FlutterVersion.v3_50_3,
    machine: MachineType.linuxMedium,
    cancelPreviousRuns: true,
    ciTriggers: [
      CITrigger.pullRequest(
        branch: '*',
        triggerPaths: [
          'firebase/{functions,generated,scripts}/**',
          'firebase/{healthcheck.ts,package.json,tsconfig*.json}',
          'package.json',
          'package-lock.json',
          'vite.config.mts',
          '.node-version',
          'openci/firebase/functions_ci.dart',
          'openci/tool/with_node.sh',
          'packages/openci_workflow/**',
          'openci/generated/**',
          '**/pubspec.yaml',
          'pubspec.lock',
          '.fvmrc',
        ],
      ),
      CITrigger.push(
        branch: 'develop',
        triggerPaths: [
          'firebase/{functions,generated,scripts}/**',
          'firebase/{healthcheck.ts,package.json,tsconfig*.json}',
          'package.json',
          'package-lock.json',
          'vite.config.mts',
          '.node-version',
          'openci/firebase/functions_ci.dart',
          'openci/tool/with_node.sh',
          'packages/openci_workflow/**',
          'openci/generated/**',
          '**/pubspec.yaml',
          'pubspec.lock',
          '.fvmrc',
        ],
      ),
    ],
  );

  ci.npm.ci(workspace: 'firebase');

  await ci.run('bash openci/tool/with_node.sh node --version');
  final package =
      jsonDecode(await File('package.json').readAsString())
          as Map<String, dynamic>;
  final npmVersion = package['packageManager'] as String;
  if (!RegExp(r'^npm@\d+\.\d+\.\d+$').hasMatch(npmVersion)) {
    throw StateError('Functions CI requires a pinned npm version.');
  }
  final tools =
      'bash openci/tool/with_node.sh npm exec --yes --package=$npmVersion --';

  await ci.run('$tools npm ci --workspace firebase');
  await ci.run(
    '$tools npm run fmt:check --workspace firebase -- healthcheck.ts functions scripts',
  );
  await ci.run('$tools npm run check --workspace firebase');
  await ci.run('$tools npm test --workspace firebase');
  await ci.run('$tools npm run test:workflow-context --workspace firebase');
}
