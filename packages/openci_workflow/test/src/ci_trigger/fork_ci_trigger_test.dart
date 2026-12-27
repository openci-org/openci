import 'package:openci_workflow/openci_workflow.dart';
import 'package:test/test.dart';

void main() {
  group('ForkCITrigger.pullRequest', () {
    test('defaults to all target branches without path filters', () {
      const trigger = ForkCITrigger.pullRequest();
      expect(trigger.branch, '*');
      expect(trigger.triggerPaths, isNull);
      expect(trigger.pathsIgnore, isNull);
    });

    test('retains its fork identity in OpenCI.init', () async {
      final ci = await OpenCI.init(
        workflowName: 'fork',
        ciTriggers: const [ForkCITrigger.pullRequest(branch: 'main')],
      );
      expect(ci.ciTriggers.single, isA<ForkCITrigger>());
      expect(ci.ciTriggers.single.type, CITriggerType.forkPullRequest);
    });

    test('accepts a target branch and triggerPaths', () {
      const trigger = ForkCITrigger.pullRequest(
        branch: 'main',
        triggerPaths: ['packages/**'],
      );
      expect(trigger.branch, 'main');
      expect(trigger.triggerPaths, ['packages/**']);
    });

    test('accepts pathsIgnore', () {
      const trigger = ForkCITrigger.pullRequest(pathsIgnore: ['docs/**']);
      expect(trigger.pathsIgnore, ['docs/**']);
    });
  });
}
