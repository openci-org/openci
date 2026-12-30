import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

void main() {
  final url = Uri.parse('http://127.0.0.1:54321/functions/v1/health');

  test('GET health returns ok without credentials', () async {
    final response = await http.get(url);

    expect(response.statusCode, 200);
    expect(jsonDecode(response.body), {'status': 'ok'});
  });

  test('HEAD health returns no body', () async {
    final response = await http.head(url);

    expect(response.statusCode, 200);
    expect(response.body, isEmpty);
  });

  test('POST health lists the allowed methods', () async {
    final response = await http.post(url);

    expect(response.statusCode, 405);
    expect(response.headers['allow'], 'GET, HEAD');
  });
}
