import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

void main() {
  const base = 'http://127.0.0.1:54321/functions/v1';

  test('Unauthenticated requests cannot confirm a GitHub connection', () async {
    final response = await http.post(
      Uri.parse('$base/github-app'),
      body: jsonEncode({'action': 'confirm'}),
    );
    expect(response.statusCode, 401);
    expect(jsonDecode(response.body), {'error': 'github_connection_failed'});
  });

  test('The app rejects ambiguous callback state before redirecting', () async {
    final state = 'n-${'a' * 43}';
    final response = await http.get(
      Uri.parse(
        '$base/github-app/callback?state=$state&state=$state&code=test',
      ),
    );
    expect(response.statusCode, 400);
    expect(response.headers['location'], isNull);
  });

  test('Unsigned webhooks are rejected by the function', () async {
    final response = await http.post(
      Uri.parse('$base/github-webhook'),
      headers: {
        'X-GitHub-Delivery': 'local-test',
        'X-GitHub-Event': 'installation',
      },
      body: jsonEncode({'action': 'deleted'}),
    );
    expect(response.statusCode, 401);
  });
}
