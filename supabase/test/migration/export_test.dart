import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../../tool/migration/export.dart';

typedef Row = Map<String, dynamic>;
const _ref =
    'projects/synthetic/secrets/openci-e3b98a4da31a127d-'
    '00000000-0000-4000-8000-000000000001/versions/7';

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

  test('pending OTP requires an explicit review for unverified UIDs', () {
    expect(fromFirebase(input), isNot(contains('review')));
    review['pendingOtpUids'] = ['missing'];
    expect(fromFirebase(input)['review'], {
      'pendingOtpUids': ['missing'],
    });
    for (final invalid in [
      ['u'],
      ['unknown'],
      ['v', 'v'],
      true,
    ]) {
      review['pendingOtpUids'] = invalid;
      expect(() => fromFirebase(input), throwsFormatException);
    }
  });

  test('a collision with an older attempt is local to the source team', () {
    (data['teams'] as List).add({
      'id': 'other',
      'name': 'Other',
      'runNumber': '1',
    });
    (data['buildJobs'] as List).addAll(<Row>[
      {...job, 'id': 'retry', 'latestRunId': 'new'},
      {...job, 'id': 'independent', 'teamId': 'other', 'latestRunId': 'third'},
    ]);
    (data['buildRuns'] as List).addAll(<Row>[
      {'id': 'old', 'buildJobId': 'retry', 'runNumber': 5},
      {...run, 'id': 'new', 'buildJobId': 'retry', 'runNumber': 6},
      {...run, 'id': 'third', 'buildJobId': 'independent'},
    ]);
    final teams = (fromFirebase(input)['manifest'] as Row)['teams'] as List;
    final history = teams.first['history'] as List;
    expect(history, hasLength(2));
    expect(history.first, isNot(contains('number')));
    expect(history.first['id'], 'j');
    expect(history.first['status'], 'succeeded');
    expect(history.first['logs'], hasLength(2));
    expect(history.last['number'], 6);
    expect(teams.first['lastRunNumber'], 8);
    expect(teams.last['history'].single['number'], 5);
    expect(teams.last['lastRunNumber'], 5);
  });

  test('missing numbers and jobs with no run keep their original metadata', () {
    run['runNumber'] = null;
    (data['buildJobs'] as List).add({
      ...job,
      'id': 'early',
      'status': 'CANCELLED',
      'latestRunId': null,
      'pullRequestNumber': '73',
    });
    final t = team();
    final history = t['history'] as List;
    expect(t['lastRunNumber'], 8);
    expect(history, hasLength(2));
    expect(history.first, isNot(contains('number')));
    expect(history.first['startedAt'], '2025-01-01T00:00:10.000Z');
    expect(history.last, isNot(contains('number')));
    expect(history.last['startedAt'], '2025-01-01T00:00:00.000Z');
    expect(history.last['pullNumber'], 73);
    expect(history.last['status'], 'cancelled');
    run['runNumber'] = 0;
    expect(team, throwsFormatException);
  });

  test('only a pinned secret in this project and team is accepted', () {
    final row = (data['secretReferences'] as List).single as Row;
    void setPath(String path) {
      row['secretVersionPath'] = path;
      review['secretScopes'] = {
        path: {'scope': 'team'},
      };
    }

    for (final path in [
      _ref.replaceFirst('synthetic', 'another-project'),
      _ref.replaceFirst('e3b98a4da31a127d', '0000000000000000'),
      _ref.replaceFirst('/versions/7', '/versions/latest'),
      _ref.replaceFirst('/versions/7', '/versions/0'),
      _ref.replaceFirst('00000000-0000-4000-8000-000000000001', 'unknown'),
      _ref.replaceFirst('/secrets/', '/locations/../secrets/'),
    ]) {
      setPath(path);
      expect(team, throwsFormatException);
    }
    setPath(
      _ref.replaceFirst('/secrets/', '/locations/asia-northeast1/secrets/'),
    );
    expect((team()['secrets'] as List).single['version'], '7');
    data['secretReferences'] = [
      row,
      {...row, 'name': 'ALIAS'},
    ];
    expect(team, throwsFormatException);
    (data['teams'] as List).add({
      'id': 'other',
      'name': 'Other',
      'runNumber': '1',
    });
    (data['secretReferences'] as List).last['teamId'] = 'other';
    expect(() => fromFirebase(input), throwsFormatException);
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
