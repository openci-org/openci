import 'dart:io';
import 'dart:math';

import 'workflow_context.dart';

class GitHubCI {
  const GitHubCI(this._context);

  final WorkflowContext Function() _context;

  Future<void> comment({required String body}) async {
    if (body.trim().isEmpty) {
      throw ArgumentError('Expected a non-empty Markdown comment.');
    }
    if (_context() is! PullRequestContext) return;

    final file = await _createTempFile();
    await file.writeAsString(body);
  }

  Future<File> _createTempFile() async {
    final output = await Directory('/tmp/openci-pr-comments').create();
    final random = Random.secure();
    final id = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final file = File.fromUri(output.uri.resolve('comment-$id.md'));
    await file.create(exclusive: true);
    return file;
  }
}
