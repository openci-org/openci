---
name: configure-flutter-goldens
description: Set up Flutter visual regression testing (VRT) on OpenCI. Use when capturing golden screenshots on Linux or writing a workflow to compare them on pull requests.
---

# Run Flutter golden tests on Linux

Use the OpenCI CLI to capture Flutter widget goldens on Linux and the workflow SDK to compare them there on pull requests. Both work independently of MCP.

## Compare goldens on pull requests

For a Flutter package at the repository root using `openci_workflow` 0.12.0 or later, save this workflow as `openci/goldens.dart`. OpenCI defaults to macOS, so set `machine` explicitly and match `flutterVersion` to the release used for capture.

```dart
import 'package:openci_workflow/openci_workflow.dart';

Future<void> main() async {
  final ci = await OpenCI.init(
    workflowName: 'Flutter goldens',
    machine: MachineType.linuxMedium,
    flutterVersion: FlutterVersion.v3_47_8,
    ciTriggers: [CITrigger.pullRequest(branch: '*')],
  );
  await ci.run('flutter test');
}
```

In a monorepo, set `currentWorkingDirectory` to the Flutter package path, such as `apps/mobile`. If the package uses `tool/openci_goldens.dart` to select tests or load fonts and fixtures, run `dart run tool/openci_goldens.dart` in the workflow. Run the comparison without `--update-goldens` so a changed image fails the check.

## Capture or refresh baselines

Select the OpenCI team that owns the GitHub repository connection in the CLI (0.10.0 or later). Teams with a verified billing card can run `openci --update-goldens` from the Flutter package, or `openci --update-goldens --dir apps/mobile` from the repository root.

The CLI submits the current working tree to Linux. Capture uses the nearest `.fvmrc` release or the image's default SDK, and passes `--update-goldens` to the package hook when present or to `flutter test` otherwise. Review the new or changed PNGs written back under `test/**/goldens/` and commit the intended baselines.
