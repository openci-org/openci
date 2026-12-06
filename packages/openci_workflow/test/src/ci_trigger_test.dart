import 'package:openci_workflow/openci_workflow.dart';
import 'package:test/test.dart';

void main() {
  group('CITrigger', () {
    test('release triggers have a separate tag filter and union identity', () {
      const all = CITrigger.release();
      const filtered = CITrigger.release(tag: 'v*');
      expect(all, const CITrigger.release(tag: '*'));
      expect(filtered, isNot(const CITrigger.push(branch: 'v*')));
      expect(filtered.branch, isNull);
      expect(filtered.triggerPaths, isNull);
      expect(filtered.pathsIgnore, isNull);
    });
    test('CITrigger.push creates push trigger with branch', () {
      const trigger = CITrigger.push(branch: 'develop');
      expect(trigger.branch, 'develop');
      expect(trigger.triggerPaths, isNull);
      expect(trigger, isA<CITrigger>());
    });

    test('CITrigger.pullRequest creates pullRequest trigger with branch', () {
      const trigger = CITrigger.pullRequest(branch: 'main');
      expect(trigger.branch, 'main');
      expect(trigger.triggerPaths, isNull);
      expect(trigger, isA<CITrigger>());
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
      expect(push.mapOrNull(push: (trigger) => trigger.pathsIgnore), [
        'docs/**',
      ]);
    });

    test('pattern callbacks keep their existing argument lists', () {
      const trigger = CITrigger.push(branch: 'main', triggerPaths: ['apps/**']);

      expect(
        CITriggerPatterns(trigger).when(
          push: (branch, triggerPaths) => triggerPaths?.single,
          pullRequest: (branch, triggerPaths) => triggerPaths?.single,
          release: (tag) => tag,
        ),
        'apps/**',
      );
      expect(
        trigger.whenOrNull(push: (branch, triggerPaths) => branch),
        'main',
      );
      expect(
        trigger.maybeWhen<String?>(
          push: (branch, triggerPaths) => null,
          orElse: () => 'fallback',
        ),
        isNull,
      );
      expect(trigger.maybeWhen(orElse: () => 'fallback'), 'fallback');
    });
  });
}
