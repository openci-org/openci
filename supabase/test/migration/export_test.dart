import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../../tool/migration/export.dart';

typedef Row = Map<String, dynamic>;
const _ref = 'projects/example/secrets/secret-a/versions/7';

void main() {
  late Row input, data, review, connection, job, run;

  setUp(() {
    connection = {
      'id': 'conn',
      'teamId': 't',
      'status': 'active',
      'githubApiBaseUrl': 'https://api.github.com',
      'githubAppId': '123',
      'installationId': '88',
      'repositoryId': '1',
      'repositoryName': 'app',
      'accountId': '8',
      'accountLogin': 'example',
    };
    job = {
      'id': 'j',
      'teamId': 't',
      'status': 'SUCCESS',
      'owner': 'example',
      'repo': 'app',
      'workflowName': 'Workflow',
      'branch': 'main',
      'latestRunId': 'last',
      'createdAt': 1735689600,
      'completedAt': '1735689631',
    };
    run = {
      'id': 'last',
      'buildJobId': 'j',
      'runNumber': '5',
      'createdAt': '1735689610',
      'logsExpireAt': '2025-01-05T00:00:00Z',
    };
    data = {
      'teams': [
        {'id': 't', 'name': 'Fixture', 'runNumber': '2'},
      ],
      'teamMembers': [
        {'teamId': 't', 'userId': 'u'},
      ],
      'gitHubConnections': [connection],
      'secretReferences': [
        {'teamId': 't', 'name': 'RELEASE_TOKEN', 'secretVersionPath': _ref},
      ],
      'buildJobs': [job],
      'buildRuns': [
        {'id': 'first', 'buildJobId': 'j', 'runNumber': '8'},
        run,
      ],
      'buildLogs': [
        {'runId': 'last', 'sequence': '2', 'stream': 'stderr', 'message': 'b'},
        {'runId': 'last', 'sequence': '1', 'stream': 'stdout', 'message': 'a'},
        {
          'runId': 'first',
          'sequence': '1',
          'stream': 'stdout',
          'message': 'old',
        },
      ],
    };
    review = {
      'supabaseUserIds': {'u': '12345678-1234-1234-1234-123456789abc'},
      'repositories': {
        'conn': {'appId': 42, 'installationId': 44, 'defaultBranch': 'main'},
      },
      'secretScopes': {
        _ref: {
          'scope': 'release',
          'repository': 'example/app',
          'workflows': ['genuineci/release.dart'],
        },
      },
      'logsRedacted': true,
    };
    input = {
      'project': 'synthetic',
      'auth': {
        'users': [
          {
            'localId': 'u',
            'email': 'ALICE@EXAMPLE.TEST',
            'emailVerified': true,
            'passwordHash': 'do-not-emit',
            'customAttributes': 'do-not-emit',
          },
          {'uid': 'v', 'email': 'alice@example.test', 'disabled': true},
          {'uid': 'missing'},
        ],
      },
      'dataConnect': data,
      'review': review,
    };
  });

  Row team() =>
      ((fromFirebase(input)['manifest'] as Row)['teams'] as List).single as Row;

  test('original Auth and Data Connect rows become a reviewed manifest', () {
    final manifest = fromFirebase(input)['manifest'] as Row;
    expect(jsonEncode(manifest), isNot(contains('do-not-emit')));
    expect((manifest['users'] as List).first, {
      'uid': 'u',
      'email': 'alice@example.test',
      'emailVerified': true,
      'disabled': false,
      'supabaseId': '12345678-1234-1234-1234-123456789abc',
    });
    final t = team();
    expect(t['lastRunNumber'], 8);
    expect(t['members'], ['u']);
    expect((t['repositories'] as List).single, {
      'host': 'github.com',
      'name': 'example/app',
      'branch': 'main',
      'repositoryId': 1,
      'ownerId': 8,
      'appId': 42,
      'installationId': 44,
    });
    final secret = (t['secrets'] as List).single as Row;
    expect(secret['version'], '7');
    expect(secret['scope'], 'release');
    final history = (t['history'] as List).single as Row;
    expect(history['number'], 5);
    expect(history['startedAt'], '2025-01-01T00:00:10.000Z');
    expect(history['logsExpireAt'], '2025-01-05T00:00:00Z');
    expect(history['logs'], [
      {'stream': 'stdout', 'text': 'a'},
      {'stream': 'stderr', 'text': 'b'},
    ]);
  });

  test('keeps high water mark and avoids conflicting legacy numbers', () {
    ((data['teams'] as List).single as Row)['runNumber'] = '30';
    (data['buildJobs'] as List).add({
      ...job,
      'id': 'other',
      'latestRunId': 'other-run',
    });
    (data['buildRuns'] as List).add({
      ...run,
      'id': 'other-run',
      'buildJobId': 'other',
    });
    final t = team();
    expect(t['lastRunNumber'], 29);
    expect((t['history'] as List).map((j) => (j as Row)['number']), [
      null,
      null,
    ]);
  });

  test('omits suspended connections and refuses missing source policy', () {
    connection['status'] = 'suspended';
    expect(team()['repositories'], isEmpty);
    connection['status'] = 'active';
    final id = connection.remove('repositoryId');
    expect(team, throwsFormatException);
    connection['repositoryId'] = id;
    review['logsRedacted'] = false;
    expect(team, throwsFormatException);
    review['logsRedacted'] = true;
    job['status'] = 'RUNNING';
    expect(team, throwsFormatException);
    job['status'] = 'SUCCESS';
    review.remove('secretScopes');
    expect(team, throwsFormatException);
  });

  test(
    'offline inventory returns only counts and never source values',
    () async {
      input['secrets'] = {_ref: 'do-not-emit'};
      final proc = await Process.start(Platform.resolvedExecutable, [
        'tool/migration/export.dart',
      ]);
      final out = proc.stdout.transform(utf8.decoder).join();
      final errors = proc.stderr.transform(utf8.decoder).join();
      proc.stdin.write(jsonEncode(input));
      await proc.stdin.close();
      expect(await proc.exitCode, 0);
      expect(await errors, isEmpty);
      expect(jsonDecode(await out), {
        'users': 3,
        'disabled': 1,
        'unverified': 2,
        'missingEmail': 1,
        'duplicateEmailRows': 2,
        'teams': 1,
        'members': 1,
        'history': 1,
        'repositories': 1,
        'secretReferences': 1,
      });
    },
  );
}
