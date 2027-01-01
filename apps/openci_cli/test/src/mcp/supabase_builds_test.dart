import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openci_cli_plus/src/credential_store/credential_config.dart';
import 'package:openci_cli_plus/src/mcp/build_api.dart';
import 'package:openci_cli_plus/src/mcp/find_jobs.dart';
import 'package:openci_cli_plus/src/mcp/job_logs.dart';
import 'package:test/test.dart';

void main() {
  const profile = AuthProfile(
    teamId: 'team',
    token: 'user-token',
    authType: 'supabase',
    serverUrl: 'https://ci.example.test',
    supabasePublishableKey: 'sb_publishable_test',
  );
  http.Response ok(Object data) => http.Response(jsonEncode(data), 200);

  test(
    'find jobs restricts the host, team, PR, SHA and emits the next page',
    () async {
      final sha = 'a' * 40;
      final api = BuildApi(
        profile,
        MockClient((request) async {
          expect(request.method, 'POST');
          expect(request.url.path, '/rest/v1/rpc/find_build_jobs');
          expect(jsonDecode(request.body), {
            'p_team_id': 'team',
            'p_host': 'git.company.test:9443',
            'p_repository': 'org/app',
            'p_pull_number': 7,
            'p_commit_sha': sha,
            'p_offset': 20,
          });
          return ok(
            List.generate(
              21,
              (index) => {
                'job_id': 'job$index',
                'status': 'succeeded',
                'workflow': 'build',
                'commit_sha': sha,
                'latest_run_id': 'run$index',
              },
            ),
          );
        }),
      );
      final result = await findJobs(api, {
        'pr_url': 'https://git.company.test:9443/org/app/pull/7',
        'commit_sha': sha,
        'cursor': 'jobs:20',
      });
      expect(result['next_cursor'], 'jobs:40');
      expect(result['jobs'], hasLength(20));
      expect((result['jobs'] as List).first, {
        'job_id': 'job0',
        'status': 'SUCCESS',
        'workflow': 'build',
        'commit_sha': sha,
        'retry_count': 0,
        'latest_run_id': 'run0',
      });
    },
  );

  test(
    'log cursor resumes across streams in one chunk and steps in one run',
    () async {
      final api = BuildApi(
        profile,
        MockClient((request) async {
          final query = request.url.queryParameters;
          expect(query['team_id'], 'eq.team');
          switch (request.url.path) {
            case '/rest/v1/build_jobs':
              expect(query['id'], 'eq.job');
              return ok([
                {
                  'id': 'job',
                  'team_id': 'team',
                  'status': 'failed',
                  'workflow_name': 'test',
                  'build_runs': [
                    {'id': 'run'},
                  ],
                },
              ]);
            case '/rest/v1/build_runs':
              expect(query['id'], 'eq.run');
              expect(query['job_id'], 'eq.job');
              return ok([
                {
                  'id': 'run',
                  'status': 'failed',
                  'build_steps': [
                    for (final i in [1, 2])
                      {
                        'position': i,
                        'id': 'step$i',
                        'status': i == 1 ? 'succeeded' : 'failed',
                        'build_log_chunks': [
                          {'count': 1},
                        ],
                      },
                  ],
                },
              ]);
            case '/rest/v1/build_log_chunks':
              expect(query['run_id'], 'eq.run');
              expect(query['order'], 'build_steps(position).asc,sequence.asc');
              expect(query['limit'], '2');
              return ok([
                {
                  'step_id': 'step1',
                  'entries': [
                    {'stream': 'stdout', 'text': 'a' * 4095},
                    {'stream': 'stderr', 'text': 'xyz'},
                  ],
                },
                {
                  'step_id': 'step2',
                  'entries': [
                    {'stream': 'stderr', 'text': 'error: failed'},
                  ],
                },
              ]);
            default:
              throw StateError('Unexpected endpoint');
          }
        }),
      );
      const args = {'job_id': 'job', 'run_id': 'run'};
      final page = await getJobLogs(api, {...args, 'cursor': '1:0'});
      expect(page['dashboard_url'], 'https://ci.example.test/?build=job');
      expect(page['next_cursor'], '1:4096');
      expect((page['entries'] as List).last['text'], 'x');
      final next = await getJobLogs(api, {
        ...args,
        'cursor': page['next_cursor'],
      });
      expect(next['failed_step'], {'id': 'step2', 'name': 'Step 2'});
      expect((next['entries'] as List).first['text'], 'yz');
      expect((next['entries'] as List).last['text'], 'error: failed');
      expect(next['next_cursor'], isNull);
    },
  );

  test('retry returns a new ID and cancel confirms only a request', () async {
    final api = BuildApi(
      profile,
      MockClient((request) async {
        if (request.method == 'GET') {
          expect(request.url.queryParameters['team_id'], 'eq.team');
          return ok([
            {'id': 'job', 'team_id': 'team', 'status': 'running'},
          ]);
        }
        expect(jsonDecode(request.body), {'p_job_id': 'job'});
        return switch (request.url.path) {
          '/rest/v1/rpc/retry_build' => ok('new-id'),
          '/rest/v1/rpc/cancel_build' => ok(true),
          _ => throw StateError('Unexpected endpoint'),
        };
      }),
    );
    expect((await api.retryInTeam('job', 0))['job_id'], 'new-id');
    final cancel = await api.cancelBuildJob(
      jobId: 'job',
      expectedRetryCount: 0,
    );
    expect(cancel['status'], 'CANCEL_REQUESTED');
    await expectLater(
      api.retryInTeam('job', 1),
      throwsA(isA<BuildReadException>()),
    );
  });

  test('no mutation leaves the active team', () async {
    final api = BuildApi(
      profile,
      MockClient((request) async {
        expect(request.method, 'GET');
        return ok([]);
      }),
    );
    await expectLater(
      api.retryInTeam('job', 0),
      throwsA(isA<BuildReadException>()),
    );
    await expectLater(
      api.cancelBuildJob(jobId: 'job', expectedRetryCount: 0),
      throwsA(isA<BuildReadException>()),
    );
  });
}
