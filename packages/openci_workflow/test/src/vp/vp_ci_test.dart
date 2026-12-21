import 'package:openci_workflow/openci_workflow.dart';
import 'package:test/test.dart';

void main() {
  test(
    'fmtCheck checks the current package or selected workspace paths',
    () async {
      final commands = <String>[];
      final ci = OpenCI(
        workflowName: 'Format',
        ciTriggers: const [],
        workspacePath: '/repo',
        commandRunner: (command, {required workingDirectory}) async {
          commands.add(command);
        },
      );

      await ci.vp.fmtCheck();
      await ci.vp.fmtCheck(
        workspace: 'my app',
        paths: ["it's.ts", 'src files', '--write'],
      );

      expect(commands, [
        'npm exec --no -- vp fmt --check',
        "npm exec --no --workspace 'my app' -- vp fmt --check -- "
            r"'it'\''s.ts' 'src files' '--write'",
      ]);
    },
  );
}
