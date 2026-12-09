import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'workflow_context.dart';

class GitHubCI {
  const GitHubCI(this._context);

  final WorkflowContext Function() _context;

  Future<void> comment({required String body}) async {
    if (body.trim().isEmpty) {
      throw ArgumentError('Expected a non-empty Markdown comment.');
    }
    if (_context() is! PullRequestContext) return;

    final url = Platform.environment['OPENCI_PR_COMMENT_URL'];
    if (url == null || url.isEmpty) {
      throw StateError('OPENCI_PR_COMMENT_URL is required.');
    }

    final token = Platform.environment['OPENCI_PR_COMMENT_TOKEN'];
    if (token == null || token.isEmpty) {
      throw StateError('OPENCI_PR_COMMENT_TOKEN is required.');
    }

    final response = await http.post(
      Uri.parse(url),
      headers: {
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json',
      },
      body: jsonEncode({'body': body}),
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpException(
        'PR comment request failed (HTTP ${response.statusCode}).',
      );
    }
  }
}
