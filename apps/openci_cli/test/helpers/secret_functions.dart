import 'dart:convert';
import 'package:http/http.dart' as http;

const secretServer = 'https://ci.example.com/proxy';
const secretFunctionUrl = '$secretServer/functions/v1/team-secrets';

Uri secretListUrl(String team, {String server = secretServer}) =>
    Uri.parse('$server/rest/v1/team_secrets').replace(
      queryParameters: {
        'team_id': 'eq.$team',
        'select': 'id,name',
        'order': 'name.asc',
      },
    );

Map<String, dynamic> secretData(http.Request request) =>
    jsonDecode(request.body) as Map<String, dynamic>;

String secretAction(http.Request request) {
  if (request.method == 'GET') return 'list';
  if (request.url.path.endsWith('/auth/v1/token')) return 'refresh';
  return secretData(request)['action'] as String;
}

String secretTeam(http.Request request) => request.method == 'GET'
    ? request.url.queryParameters['team_id']!.substring(3)
    : secretData(request)['team_id'] as String;

http.Response secretList(Iterable<String> names) => http.Response(
  jsonEncode([
    for (final (i, name) in names.indexed) {'name': name, 'id': 'secret-$i'},
  ]),
  200,
  headers: {'content-type': 'application/json'},
);

http.Response savedSecret() => http.Response('{"id":"secret-0"}', 200);
