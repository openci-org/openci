import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openci_cli_plus/src/credential_store/credential_config.dart';
import 'package:openci_cli_plus/src/mcp/build_api.dart';
import 'package:test/test.dart';

void main() {
  test('retryBuildJob sends the observed zero count in one mutation', () async {
    const profile = AuthProfile(
      authType: 'firebase',
      firebaseProjectId: 'demo-openci',
      token: 'test-token',
    );
    final requests = <http.Request>[];
    final client = MockClient((request) async {
      requests.add(request);
      return http.Response('{"data":{"retried":1}}', 200);
    });

    final api = BuildApi(profile, client);
    final result = await api.retryBuildJob(jobId: 'job', expectedRetryCount: 0);

    final request = requests.single;
    expect(request.method, 'POST');
    expect(request.url.path, endsWith('/connectors/builds:executeMutation'));
    expect(request.headers['X-Firebase-Auth-Token'], profile.token);
    expect(jsonDecode(request.body), {
      'operationName': 'RetryBuildJob',
      'variables': {'id': 'job', 'expectedRetryCount': 0},
    });
    expect(result, {'retried': 1});
  });

  group('cancelBuildJob', () {
    const profile = AuthProfile(
      authType: 'firebase',
      firebaseProjectId: 'demo-openci',
      teamId: 'team',
      token: 'test-token',
    );
    const job = {'id': 'job', 'status': 'CANCELLED', 'retryCount': 0};
    for (final changed in [0, 1]) {
      test(
        'confirms the selected attempt when $changed rows changed',
        () async {
          final requests = <http.Request>[];
          final api = BuildApi(
            profile,
            MockClient((request) async {
              requests.add(request);
              return http.Response(
                jsonEncode({
                  'data': {
                    'cancelled': changed,
                    'result': {'job': job},
                  },
                }),
                200,
              );
            }),
          );
          expect(
            await api.cancelBuildJob(jobId: 'job', expectedRetryCount: 0),
            {'job_id': 'job', 'status': 'CANCELLED', 'retry_count': 0},
          );
          final request = requests.single;
          expect(
            request.url.path,
            endsWith('/connectors/builds:executeMutation'),
          );
          expect(request.headers['X-Firebase-Auth-Token'], profile.token);
          expect(jsonDecode(request.body), {
            'operationName': 'CancelBuildJob',
            'variables': {
              'id': 'job',
              'teamId': 'team',
              'expectedRetryCount': 0,
            },
          });
        },
      );
    }
    test('requires confirmation of this job, status and retry count', () async {
      for (final returned in [
        null,
        {...job, 'id': 'other'},
        {...job, 'status': 'QUEUED'},
        {...job, 'retryCount': 1},
      ]) {
        final api = BuildApi(
          profile,
          MockClient(
            (_) async => http.Response(
              jsonEncode({
                'data': {
                  'cancelled': 1,
                  'result': {'job': returned},
                },
              }),
              200,
            ),
          ),
        );
        await expectLater(
          api.cancelBuildJob(jobId: 'job', expectedRetryCount: 0),
          throwsA(
            isA<BuildReadException>().having(
              (e) => e.message,
              'message',
              contains('did not confirm'),
            ),
          ),
        );
      }
    });
  });
}
