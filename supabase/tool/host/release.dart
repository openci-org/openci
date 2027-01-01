import 'dart:io';

import 'compose.dart';
import 'settings.dart';

// Only an operator-promoted branch on the deployment clone's pinned origin.
// No GitHub tokens or access to the Docker socket need to enter a PR runner.
Future<void> update() async {
  Future<String> git(List<String> args) => run('git', args, confidential: true);
  if ((await git(['status', '--porcelain'])).isNotEmpty) {
    throw StateError('Deploy only from a clean, dedicated checkout');
  }
  await git(['fetch', '--no-tags', 'origin', 'refs/heads/genuineci-deploy']);
  final next = await git(['rev-parse', '--verify', 'FETCH_HEAD^{commit}']);
  final head = await git(['rev-parse', 'HEAD']);
  final marker = File('.env.deployed');
  if (marker.existsSync() &&
      marker.readAsStringSync().trim() == next &&
      head == next) {
    return;
  }
  // Fail before pausing if a force push or a database image change needs review.
  await git(['merge-base', '--is-ancestor', head, next]);
  final composeFile = await git([
    'show',
    '$next:supabase/runtime/compose.yaml',
  ]);
  if (!composeFile.contains('image: $postgresImage\n')) {
    throw StateError('Review the Postgres image upgrade offline');
  }
  await drain();
  if (next != head) {
    // Do not swap bind-mounted source underneath running functions.
    await dc([
      'stop',
      '--timeout',
      '90',
      'kong',
      'dashboard-api',
      'github-webhook',
      'build-runtime',
    ]);
    await git(['merge', '--ff-only', '--no-overwrite-ignore', next]);
  }
  // Run the new release's tooling, including any changed migration logic.
  await run(Platform.resolvedExecutable, [
    'pub',
    'get',
    '--enforce-lockfile',
  ], confidential: true);
  await run(Platform.resolvedExecutable, ['tool/host.dart', 'deploy']);
  final partial = File('.env.release-${randomKey(8)}');
  privateFile(partial.path, '$next\n');
  await partial.rename(marker.path);
  stdout.writeln('Deployed $next');
}
