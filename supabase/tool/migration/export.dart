// Offline conversion of a reviewed Firebase Auth JSON export and SQL Connect
// rows. This module has no API clients and never emits raw users or logs.
import 'dart:convert';
import 'dart:io';

typedef _Row = Map<String, dynamic>;
Never _invalid() =>
    throw const FormatException('Incomplete or ambiguous Firebase export');
String _id(Object? field) =>
    field is String && field.isNotEmpty ? field : _invalid();
int _number(Object? field) {
  final value = switch (field) {
    int v => v,
    String v => int.tryParse(v),
    _ => null,
  };
  return value != null && value >= 1 && value <= 9007199254740991
      ? value
      : _invalid();
}

String _time(Object? field) => DateTime.fromMillisecondsSinceEpoch(
  _number(field) * 1000,
  isUtc: true,
).toIso8601String();
List<_Row> _rows(Object? data) => (data as List).cast<_Row>();
_Row _object(Object? value) => (value ?? <String, dynamic>{}) as _Row;

List<_Row> _accounts(_Row input) {
  final links = _object(_object(input['review'])['supabaseUserIds']);
  final accounts = _rows(_object(input['auth'])['users']);
  return [
    for (final u in accounts)
      {
        'uid': _id(u['uid'] ?? u['localId']),
        'email': u['email'] is String
            ? (u['email'] as String).trim().toLowerCase()
            : '',
        'disabled': u['disabled'] ?? false,
        'emailVerified': u['emailVerified'] == true,
        if (links.containsKey(u['uid'] ?? u['localId']))
          'supabaseId': links[u['uid'] ?? u['localId']],
      },
  ];
}

_Row _repo(_Row item, _Row review) {
  final api = Uri.parse(_id(item['githubApiBaseUrl']));
  if (api.scheme != 'https' ||
      api.host.isEmpty ||
      api.userInfo.isNotEmpty ||
      api.hasQuery ||
      api.hasFragment) {
    _invalid();
  }
  final choice = _object(_object(review['repositories'])[item['id']]);
  final owner = _id(item['accountLogin']);
  final name = _id(item['repositoryName']);
  return {
    'host': api.host == 'api.github.com' ? 'github.com' : api.authority,
    'appId': _number(choice['appId'] ?? item['githubAppId']),
    'installationId': _number(
      choice['installationId'] ?? item['installationId'],
    ),
    'ownerId': _number(item['accountId']),
    'repositoryId': _number(item['repositoryId']),
    'name': '$owner/$name',
    // SQL Connect did not store this. Require an explicit value.
    'branch': _id(choice['defaultBranch']),
  };
}

_Row _secret(_Row row, _Row review) {
  final reference = _id(row['secretVersionPath']);
  final match = RegExp(
    r'^projects/[^/]+/(?:locations/[^/]+/)?secrets/[^/]+/versions/([1-9][0-9]*)$',
  ).firstMatch(reference);
  if (match == null) _invalid();
  final policy = _object(_object(review['secretScopes'])[reference]);
  final scope = _id(policy['scope']);
  return {
    'name': _id(row['name']),
    'version': match[1],
    'ref': reference,
    'scope': scope,
    if (scope != 'team') ...{
      'repository': policy['repository'],
      'workflows': policy['workflows'],
      if (scope == 'hosting') 'branch': policy['branch'],
    },
  };
}

String _status(Object? field) => switch (field) {
  'SUCCESS' => 'succeeded',
  'FAILURE' => 'failed',
  'CANCELLED' => 'cancelled',
  'TIMED_OUT' => 'timed_out',
  'SKIPPED' => 'skipped',
  _ => _invalid(),
};

/// Only the latest attempt is representable by the new single-run job model.
/// Account for every attempt when reserving the team's next run number.
_Row _history(_Row job, _Row? run, List<_Row> logs) {
  if (run != null && run['buildJobId'] != job['id']) _invalid();
  final expiry = run?['logsExpireAt'] as String?;
  if (expiry != null) {
    logs.sort(
      (a, b) => _number(a['sequence']).compareTo(_number(b['sequence'])),
    );
    if (logs.map((l) => _number(l['sequence'])).toSet().length != logs.length) {
      _invalid();
    }
  }
  final owner = _id(job['owner']), repo = _id(job['repo']);
  return {
    'id': _id(job['id']),
    'workflow': _id(job['workflowName']),
    'repository': '$owner/$repo',
    if (run?['runNumber'] != null) 'number': _number(run!['runNumber']),
    'status': _status(job['status']),
    'startedAt': _time(run?['createdAt'] ?? job['createdAt']),
    'finishedAt': _time(job['completedAt'] ?? job['updatedAt']),
    'branch': job['branch'],
    'headSha': job['commitSha'],
    if (job['pullRequestNumber'] != null)
      'pullNumber': _number(job['pullRequestNumber']),
    if (expiry != null && logs.isNotEmpty) ...{
      'logsExpireAt': expiry,
      'redacted': true,
      'logs': [
        for (final l in logs) {'stream': l['stream'], 'text': l['message']},
      ],
    },
  };
}

/// Converts only the whitelisted schema fields. Raw hashes, provider claims,
/// OAuth sessions, custom attributes and raw deployment credentials stay out.
Map<String, dynamic> fromFirebase(Map<String, dynamic> bundle) {
  final data = bundle['dataConnect'] as _Row;
  final review = _object(bundle['review']);
  final users = _accounts(bundle);
  final teams = <String, _Row>{};
  for (final row in _rows(data['teams'])) {
    final id = _id(row['id']);
    if (teams.containsKey(id)) _invalid();
    teams[id] = {
      'id': id,
      'name': _id(row['name']),
      'members': <String>[],
      'repositories': <_Row>[],
      'secrets': <_Row>[],
      'history': <_Row>[],
      'lastRunNumber': _number(row['runNumber']) - 1,
    };
  }
  _Row team(_Row row) => teams[_id(row['teamId'])] ?? _invalid();
  for (final member in _rows(data['teamMembers'])) {
    (team(member)['members'] as List).add(_id(member['userId']));
  }
  for (final repo in _rows(
    data['gitHubConnections'] ?? data['githubConnections'],
  )) {
    if (repo['status'] == 'suspended' || repo['status'] == 'removed') continue;
    if (repo['status'] != 'active' || repo['repositoryId'] == null) _invalid();
    (team(repo)['repositories'] as List).add(_repo(repo, review));
  }
  for (final secret in _rows(data['secretReferences'])) {
    (team(secret)['secrets'] as List).add(_secret(secret, review));
  }
  final jobs = <String, _Row>{};
  for (final job in _rows(data['buildJobs'])) {
    final id = _id(job['id']);
    if (jobs.containsKey(id)) _invalid();
    jobs[id] = job;
  }
  final runs = <String, _Row>{};
  for (final run in _rows(data['buildRuns'])) {
    final id = _id(run['id']);
    if (runs.containsKey(id)) _invalid();
    runs[id] = run;
    final owner = team(jobs[_id(run['buildJobId'])] ?? _invalid());
    if (run['runNumber'] != null) {
      final n = _number(run['runNumber']);
      if (n > (owner['lastRunNumber'] as int)) owner['lastRunNumber'] = n;
    }
  }
  final logs = <String, List<_Row>>{};
  for (final entry in _rows(data['buildLogs'] ?? [])) {
    final id = _id(entry['runId']);
    if (review['logsRedacted'] != true || !runs.containsKey(id)) _invalid();
    (logs[id] ??= []).add(entry);
  }
  for (final job in jobs.values) {
    final runId = job['latestRunId'];
    final run = runId == null ? null : runs[runId] ?? _invalid();
    (team(job)['history'] as List).add(
      _history(job, run, logs[runId] ?? []),
    );
  }
  // Early Firebase runs were numbered within a job, not across the team.
  // Keep history without inventing new numbers for collisions. The floor
  // above still includes every attempt.
  for (final team in teams.values) {
    final history = _rows(team['history']);
    final seen = <int>{}, ambiguous = <int>{};
    for (final item in history) {
      final number = item['number'];
      if (number is int && !seen.add(number)) ambiguous.add(number);
    }
    for (final item in history) {
      if (ambiguous.contains(item['number'])) item.remove('number');
    }
  }
  return {
    'manifest': {
      'version': 1,
      'project': _id(bundle['project']),
      'users': users,
      'teams': teams.values.toList(),
    },
    if (bundle.containsKey('secrets')) 'secrets': bundle['secrets'],
  };
}

/// Offline inventory. Any actual import goes through import.dart's separate
/// read-only preflight and explicit --apply.
Future<void> main() async {
  try {
    final source =
        jsonDecode(await stdin.transform(utf8.decoder).join()) as _Row;
    final data = fromFirebase(source)['manifest'] as _Row;
    final users = _rows(data['users']), teams = _rows(data['teams']);
    final counts = <String, int>{};
    for (final row in users) {
      final key = row['email'] as String;
      counts[key] = (counts[key] ?? 0) + 1;
    }
    int total(String field) =>
        teams.fold(0, (n, row) => n + (row[field] as List).length);
    stdout.writeln(
      jsonEncode({
        'users': users.length,
        'disabled': users.where((u) => u['disabled'] != false).length,
        'unverified': users.where((u) => u['emailVerified'] != true).length,
        'missingEmail': users.where((u) => u['email'] == '').length,
        'duplicateEmailRows': users
            .where((u) => u['email'] != '' && counts[u['email']]! > 1)
            .length,
        'teams': teams.length,
        'members': total('members'),
        'history': total('history'),
        'repositories': total('repositories'),
        'secretReferences': total('secrets'),
      }),
    );
  } on Object {
    stderr.writeln(
      'Export review failed. Verify the source and policy fields.',
    );
    exitCode = 1;
  }
}
