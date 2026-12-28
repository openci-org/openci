import 'package:openci_workflow/openci_workflow.dart';
import 'package:test/test.dart';

void main() {
  group('CITrigger', () {
    test('release triggers filter by tag and have no branch filters', () {
      const all = CITrigger.release();
      const filtered = CITrigger.release(tag: 'v*');
      expect(all.tag, '*');
      expect(filtered.tag, 'v*');
      expect(filtered.type, CITriggerType.release);
      expect(filtered.branch, isNull);
      expect(filtered.triggerPaths, isNull);
      expect(filtered.pathsIgnore, isNull);
    });

    test('CITrigger.push creates push trigger with branch', () {
      const trigger = CITrigger.push(branch: 'develop');
      expect(trigger.branch, 'develop');
      expect(trigger.triggerPaths, isNull);
      expect(trigger.type, CITriggerType.push);
    });

    test('CITrigger.pullRequest creates pullRequest trigger with branch', () {
      const trigger = CITrigger.pullRequest(branch: 'main');
      expect(trigger.branch, 'main');
      expect(trigger.triggerPaths, isNull);
      expect(trigger.type, CITriggerType.pullRequest);
    });

    test('changed-file conditions support const triggers', () {
      const push = CITrigger.push(branch: 'main', triggerPaths: ['apps/**']);
      const pullRequest = CITrigger.pullRequest(
        branch: 'main',
        triggerPaths: ['packages/**'],
      );

      expect(push.triggerPaths, ['apps/**']);
      expect(pullRequest.triggerPaths, ['packages/**']);
    });

    test('const push and pull request triggers accept pathsIgnore', () {
      const push = CITrigger.push(branch: 'main', pathsIgnore: ['docs/**']);
      const pullRequest = CITrigger.pullRequest(
        branch: 'main',
        pathsIgnore: ['README.md'],
      );

      expect(push.pathsIgnore, ['docs/**']);
      expect(pullRequest.pathsIgnore, ['README.md']);
    });
  });
}
