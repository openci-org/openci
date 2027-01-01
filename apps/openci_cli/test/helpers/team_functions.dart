import 'dart:convert';

String encodeTeams(List<Object?> teams) => jsonEncode(teams);
String encodeTeamResponse(Object? body) => jsonEncode(body);

Uri teamsUrl(String serverUrl) =>
    Uri.parse(
      '${serverUrl.replaceFirst(RegExp(r'/+$'), '')}/rest/v1/teams',
    ).replace(
      queryParameters: {
        'select': 'id,name,createdAt:created_at,updatedAt:updated_at',
        'order': 'id.asc',
        'limit': '100',
      },
    );

Uri refreshUrl(String serverUrl) => Uri.parse(
  '${serverUrl.replaceFirst(RegExp(r'/+$'), '')}/auth/v1/token?grant_type=refresh_token',
);
