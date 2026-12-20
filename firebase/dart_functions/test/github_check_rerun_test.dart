import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openci_dart_functions/src/github_workflows.dart';
import 'package:openci_dart_functions/src/planning_event.dart';
import 'package:test/test.dart';

void main() {
  final sha = 'a' * 40;
  final check = {
    'app': {'id': 1},
    'id': 42,
    'head_sha': sha,
    'check_suite': {'id': 7},
    'external_id': 'build-job:original:run:1',
    'status': 'completed',
    'conclusion': 'failure',
    'completed_at': '2026-12-01T12:00:00Z',
  };
  PlanningEvent? parse(String type, Map<String, Object?> target) =>
      PlanningEvent.parse(
        type,
        jsonEncode({
          'action': 'rerequested',
          'repository': {
            'id': 10,
            'name': 'app',
            'owner': {'id': 20, 'login': 'org'},
          },
          'installation': {'id': 30},
          type: target,
        }),
      );

  test(
    'ignores active, skipped and shared checks and rejects malformed IDs',
    () {
      for (final change in [
        {'status': 'in_progress'},
        {'conclusion': 'skipped'},
        {'external_id': 'shared-pr-head:$sha'},
      ]) {
        expect(parse('check_run', {...check, ...change}), isNull);
      }
      expect(
        () => parse('check_run', {...check, 'id': 0}),
        throwsA(isA<InvalidPlanningInput>()),
      );
      expect(
        PlanningEvent.parse('check_suite', '{"action":"requested"}'),
        isNull,
      );
    },
  );

  test(
    'a suite reads only its own completed checks across pages at request time',
    () async {
      final event = parse('check_suite', {
        'app': {'id': 1},
        'id': 7,
        'head_sha': sha,
        'check_runs_url': 'https://untrusted.example.com/',
        'updated_at': '2026-12-01T12:01:00Z',
      })!;
      final calls = <String>[];
      final github = GitHubWorkflows(
        appJwt: () => 'jwt',
        apiBaseUrl: 'https://github.example.test/api/v3',
        client: MockClient((request) async {
          expect(request.url.origin, 'https://github.example.test');
          expect(request.followRedirects, isFalse);
          calls.add(request.method);
          if (request.method == 'POST') {
            expect(
              request.url.path,
              '/api/v3/app/installations/30/access_tokens',
            );
            expect(jsonDecode(request.body), {
              'permissions': {'checks': 'read'},
              'repository_ids': [10],
            });
            return http.Response('{"token":"scoped"}', 201);
          }
          expect(request.headers['authorization'], 'Bearer scoped');
          if (request.method == 'DELETE') {
            expect(request.url.path, '/api/v3/installation/token');
            return http.Response('', 204);
          }
          expect(
            request.url.path,
            '/api/v3/repos/org/app/check-suites/7/check-runs',
          );
          expect(request.url.queryParameters, {
            'filter': 'latest',
            'per_page': '100',
            'page': '${calls.length - 1}',
          });
          final runs = calls.length == 2
              ? [
                  check,
                  {
                    ...check,
                    'id': 43,
                    'app': {'id': 2},
                  },
                  {
                    ...check,
                    'id': 44,
                    'check_suite': {'id': 8},
                  },
                  {...check, 'id': 45, 'head_sha': 'b' * 40},
                  {...check, 'id': 46, 'completed_at': '2026-12-01T12:02:00Z'},
                  for (var i = 0; i < 95; i++)
                    {...check, 'id': 100 + i, 'conclusion': 'skipped'},
                ]
              : [
                  check,
                  {...check, 'id': 47, 'conclusion': 'success'},
                ];
          return http.Response(
            jsonEncode({'total_count': 102, 'check_runs': runs}),
            200,
          );
        }),
      );
      expect(await github.resolveCheckRunIds(event, '2'), isEmpty);
      expect(calls, isEmpty);
      expect(await github.resolveCheckRunIds(event, '1'), ['42', '47']);
      expect(calls, ['POST', 'GET', 'GET', 'DELETE']);
    },
  );
}
