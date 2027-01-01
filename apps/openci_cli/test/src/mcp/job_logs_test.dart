import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openci_cli_plus/src/auth/cloud_profile.dart';
import 'package:openci_cli_plus/src/auth/supabase_api.dart';
import 'package:openci_cli_plus/src/mcp/build_api.dart';
import 'package:openci_cli_plus/src/mcp/job_logs.dart';
import 'package:test/test.dart';

void main() {
  final profile = cloudProfile.copyWith(token: 'token', teamId: 'team');
  late Map<String, Object?> job;
  late Map<String, Object?> run;
  late List<Map<String, Object?>> entries;
  late List<String> calls;
  late BuildApi api;
  setUp(() {
    job = {'teamId': 'team', 'status': 'failed'};
    run = {};
    entries = [
      {
        'sequence': '1',
        'stepId': 'test',
        'stream': 'stdout',
        'message': 'a' * 4500,
      },
      {
        'sequence': '2',
        'stepId': 'test',
        'stream': 'stderr',
        'message': 'Error: expected 3 but got 2\n${'b' * 5000}',
      },
    ];
    calls = [];
    api = BuildApi(
      profile,
      MockClient((request) async {
        expect(request.headers['Authorization'], 'Bearer token');
        expect(request.followRedirects, isFalse);
        final params = request.url.queryParameters;
        expect(params['team_id'], 'eq.team');
        final op = request.url.pathSegments.last;
        calls.add(op);
        final data = switch (op) {
          'build_jobs' => [
            {
              'id': 'job',
              'team_id': job['teamId'],
              'status': job['status'],
              'workflow_name': 'Flutter',
              'build_runs': [
                {'id': 'run-two'},
              ],
            },
          ],
          'build_runs' when params['job_id'] == 'eq.job' => [
            {
              'id': 'run-two',
              'status': 'failed',
              'finished_at': run['finished_at'],
              'build_steps': [
                {
                  'id': 'test',
                  'status': 'failed',
                  'position': 1,
                  'build_log_chunks': [
                    {'count': entries.length},
                  ],
                },
              ],
            },
          ],
          'build_log_chunks' when params['run_id'] == 'eq.run-two' => [
            for (final entry
                in entries
                    .skip(int.parse(params['offset']!))
                    .take(int.parse(params['limit']!)))
              {
                'step_id': 'test',
                'entries': [
                  {'stream': entry['stream'], 'text': entry['message']},
                ],
              },
          ],
          _ => throw StateError('Unexpected request'),
        };
        return http.Response.bytes(utf8.encode(jsonEncode(data)), 200);
      }),
    );
  });
  test('keeps Unicode characters intact across log pages', () async {
    entries.first['message'] = '${'a' * 4095}🚀';
    final first = await getJobLogs(api, {
      'job_id': 'job',
      'run_id': 'run-two',
      'cursor': '1:0',
    });
    expect(first['next_cursor'], '1:4095');
    final next = await getJobLogs(api, {
      'job_id': 'job',
      'run_id': 'run-two',
      'cursor': first['next_cursor'],
    });
    expect((next['entries'] as List).first['text'], '🚀');
  });
  test(
    'focuses the initial excerpt and resumes the same run inside a long entry',
    () async {
      final first = await getJobLogs(api, {'job_id': 'job'});
      expect(first['dashboard_url'], 'https://dashboard.openci.org/?build=job');
      expect(first['failed_step'], {'id': 'test', 'name': 'Step 1'});
      expect(first['first_cursor'], '1:0');
      final parts = (first['entries'] as List).cast<Map>();
      expect(parts.last['text'], startsWith('Error: expected 3'));
      expect(
        parts.fold<int>(0, (sum, p) => sum + (p['text'] as String).length),
        4096,
      );
      final rest = await getJobLogs(api, {
        'job_id': 'job',
        'run_id': first['run_id'],
        'cursor': first['next_cursor'],
      });
      expect(
        '${parts.last['text']}${(rest['entries'] as List).single['text']}',
        entries.last['message'],
      );
      expect(rest.containsKey('next_cursor'), isFalse);
    },
  );
  test(
    'a queued retry only reads historical logs when the run is explicit',
    () async {
      job['status'] = 'QUEUED';
      expect(
        (await getJobLogs(api, {'job_id': 'job'}))['log_status'],
        'no_run',
      );
      expect(calls, ['build_jobs']);
      expect(
        (await getJobLogs(api, {
          'job_id': 'job',
          'run_id': 'run-two',
        }))['run_id'],
        'run-two',
      );
    },
  );
  test(
    'limits reads to the selected team even for multi-team members',
    () async {
      job['teamId'] = 'other';
      await expectLater(
        getJobLogs(api, {'job_id': 'job'}),
        throwsA(isA<BuildReadException>()),
      );
      expect(calls, ['build_jobs']);
    },
  );
  test('reports expiry without requesting deleted pages', () async {
    entries.clear();
    run['finished_at'] = '2000-01-01T00:00:00Z';
    expect((await getJobLogs(api, {'job_id': 'job'}))['log_status'], 'expired');
    expect(calls, ['build_jobs', 'build_runs']);
  });
  test('keeps private error details out of MCP', () async {
    final denied = BuildApi(
      profile,
      MockClient((_) async => http.Response('private detail', 403)),
    );
    await expectLater(
      getJobLogs(denied, {'job_id': 'job'}),
      throwsA(
        isA<SupabaseRequestException>().having(
          (e) => e.toString(),
          'message',
          isNot(contains('private detail')),
        ),
      ),
    );
  });
}
