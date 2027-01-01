// Offline conversion of a reviewed Firebase Auth JSON export and SQL Connect
// rows. This module has no API clients and never emits raw users or logs.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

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

/// Only the operator review may opt in a specific unverified Firebase UID.
/// Reject stale approvals before creating any accounts.
Set<String> reviewedPendingOtpUids(
  Map<String, dynamic> input,
  List<Map<String, dynamic>> users,
) {
  final selected = _object(input['review'])['pendingOtpUids'] ?? const [];
  if (selected is! List) _invalid();
  final ids = selected.map(_id).toSet();
  if (ids.length != selected.length) _invalid();
  final unverified = {
    for (final user in users)
      if (user['emailVerified'] == false) user['uid'],
  };
  if (!unverified.containsAll(ids)) _invalid();
  return ids;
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

/// Match the Secret Manager resource created by ManagedSecretVault, including
/// its team prefix. Validate before collecting values and again on import.
class FirebaseSecretReferences {
  FirebaseSecretReferences(this.project);

  final String project;
  final _claimed = <String>{};
  static final _path = RegExp(
    r'^projects/([a-z0-9-]+)/(?:locations/[a-z0-9-]+/)?secrets/'
    r'openci-([0-9a-f]{16})-[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}'
    r'/versions/([1-9][0-9]*)$',
  );

  String claim(String teamId, String reference) {
    final match = _path.firstMatch(reference);
    final team = sha256
        .convert(utf8.encode(teamId))
        .toString()
        .substring(0, 16);
    if (match == null ||
        match[1] != project ||
        match[2] != team ||
        !_claimed.add(reference)) {
      _invalid();
    }
    return match[3]!;
  }
}

_Row _secret(_Row row, _Row review, FirebaseSecretReferences references) {
  final reference = _id(row['secretVersionPath']);
  final version = references.claim(_id(row['teamId']), reference);
  final policy = _object(_object(review['secretScopes'])[reference]);
  final scope = _id(policy['scope']);
  return {
    'name': _id(row['name']),
    'version': version,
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
  final project = _id(bundle['project']);
  final references = FirebaseSecretReferences(project);
  final data = bundle['dataConnect'] as _Row;
  final review = _object(bundle['review']);
  final users = _accounts(bundle);
  final pending = reviewedPendingOtpUids(bundle, users);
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
    (team(secret)['secrets'] as List).add(_secret(secret, review, references));
  }
  final jobs = <String, _Row>{};
  for (final job in _rows(data['buildJobs'])) {
    final id = _id(job['id']);
    if (jobs.containsKey(id)) _invalid();
    jobs[id] = job;
  }
  final runs = <String, _Row>{};
  final numbers = <(String, int)>{}, ambiguous = <(String, int)>{};
  for (final run in _rows(data['buildRuns'])) {
    final id = _id(run['id']);
    if (runs.containsKey(id)) _invalid();
    runs[id] = run;
    final owner = team(jobs[_id(run['buildJobId'])] ?? _invalid());
    if (run['runNumber'] != null) {
      final n = _number(run['runNumber']);
      final key = (owner['id'] as String, n);
      if (!numbers.add(key)) ambiguous.add(key);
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
    final item = _history(job, run, logs[runId] ?? []);
    // Early numbers were per job. A previous attempt may also have used
    // this number, even though only the latest attempt will be displayed.
    final owner = team(job);
    if (ambiguous.contains((owner['id'], item['number']))) {
      item.remove('number');
    }
    (owner['history'] as List).add(item);
  }
  return {
    'manifest': {
      'version': 1,
      'project': project,
      'users': users,
      'teams': teams.values.toList(),
    },
    if (pending.isNotEmpty) 'review': {'pendingOtpUids': pending.toList()},
    if (bundle.containsKey('secrets')) 'secrets': bundle['secrets'],
  };
}

/// Offline inventory. Any actual import goes through import.dart's separate
/// read-only preflight and explicit --apply.
Future<void> main() async {
  try {
    final source =
        jsonDecode(await stdin.transform(utf8.decoder).join()) as _Row;
    final envelope = fromFirebase(source);
    final data = envelope['manifest'] as _Row;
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
        if (envelope.containsKey('review'))
          'pendingOtpReviewed':
              (envelope['review']['pendingOtpUids'] as List).length,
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
