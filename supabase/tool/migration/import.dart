// Operator-only migration. Read reviewed metadata and ephemeral secret values
// only from stdin. Never log raw input, connection strings or database errors.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:postgres/postgres.dart';
import 'package:supabase/supabase.dart'
    show GoTrueAdminApi, AdminUserAttributes;

import 'export.dart'
    show FirebaseSecretReferences, fromFirebase, reviewedPendingOtpUids;

typedef Json = Map<String, dynamic>;

void _check(bool valid) {
  if (!valid) throw const FormatException('Invalid migration document');
}

const _maxNumber = 9007199254740991;
final _uuid = RegExp(r'^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$');
final _email = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');
String _str(Object? v) {
  _check(
    v is String &&
        v.trim().isNotEmpty &&
        v.length <= 320 &&
        !v.contains('\u0000'),
  );
  return v as String;
}

int _number(Object? v) {
  _check(v is int && v > 0 && v <= _maxNumber);
  return v as int;
}

List<Json> _rows(Object? v) => (v as List).cast<Json>();
String _digest(Json team) =>
    sha256.convert(utf8.encode(jsonEncode(team))).toString();

class Report {
  final quarantine = <String>[];
  int accounts = 0,
      teams = 0,
      replayed = 0,
      reauthorize = 0,
      credentials = 0,
      jobs = 0;
  Json json(bool apply) => {
    'mode': apply ? 'apply' : 'dry-run',
    'accounts': accounts,
    'teams': teams,
    'replayedTeams': replayed,
    'requiresAuthorization': reauthorize,
    'secrets': credentials,
    'history': jobs,
    'quarantine': quarantine,
  };
}

void _validateTeam(
  Json team,
  Json secrets,
  FirebaseSecretReferences references,
  bool apply,
) {
  final id = _str(team['id']);
  _str(team['name']);
  final members = (team['members'] as List).map(_str).toList();
  _check(members.isNotEmpty && members.toSet().length == members.length);
  final last = team['lastRunNumber'];
  _check(last is int && last >= 0 && last < _maxNumber);
  final repos = <String>{};
  for (final r in _rows(team['repositories'])) {
    _check(
      RegExp(r'^[a-z0-9.-]+(:\d+)?$').hasMatch(_str(r['host'])),
    );
    _check(RegExp(r'^[\w.-]+/[\w.-]+$').hasMatch(_str(r['name'])));
    _str(r['branch']);
    for (final field in [
      'appId',
      'ownerId',
      'repositoryId',
      'installationId',
    ]) {
      _number(r[field]);
    }
    _check(repos.add(r['name'] as String));
  }
  final names = <String>{};
  for (final s in _rows(team['secrets'])) {
    _check(names.add(_str(s['name'])) && !s.containsKey('value'));
    final key = _str(s['ref']);
    _check(references.claim(id, key) == s['version']);
    if (apply) {
      final value = secrets[key];
      _check(
        value is String &&
            value.isNotEmpty &&
            !value.contains('\u0000') &&
            utf8.encode(value).length <= 65536,
      );
    }
    if (s['scope'] == 'team') continue;
    _check(
      ['hosting', 'release'].contains(s['scope']) &&
          repos.contains(s['repository']),
    );
    if (s['scope'] == 'hosting') _str(s['branch']);
    final workflows = (s['workflows'] as List).map(_str).toList();
    _check(
      workflows.isNotEmpty &&
          workflows.every(
            RegExp(r'^(genuineci|openci)/(?:[\w-]+/)*[\w.-]+\.dart$').hasMatch,
          ),
    );
  }
  final numbers = <int>{};
  for (final job in _rows(team['history'] ?? [])) {
    if (job['number'] != null) {
      _check(
        numbers.add(_number(job['number'])) &&
            (job['number'] as int) <= (last as int),
      );
    }
    _str(job['id']);
    _str(job['workflow']);
    _str(job['repository']);
    _check(
      [
        'succeeded',
        'failed',
        'cancelled',
        'timed_out',
        'skipped',
      ].contains(job['status']),
    );
    final start = DateTime.parse(_str(job['startedAt']));
    final end = DateTime.parse(_str(job['finishedAt']));
    _check(
      start.isUtc &&
          end.isUtc &&
          !end.isBefore(start) &&
          !end.isAfter(DateTime.now().toUtc()),
    );
    final logs = _rows(job['logs'] ?? []);
    if (job['logsExpireAt'] != null) {
      _check(DateTime.parse(_str(job['logsExpireAt'])).isUtc);
    }
    if (logs.isNotEmpty) _check(job['redacted'] == true);
    for (final entry in logs) {
      _check(
        ['stdout', 'stderr'].contains(entry['stream']) &&
            entry['text'] is String,
      );
      final line = entry['text'] as String;
      _check(
        utf8.encode(jsonEncode(line)).length <= 60000 &&
            !line.contains('\u0000'),
      );
      for (final secret in secrets.values.whereType<String>()) {
        _check(secret.isEmpty || !line.contains(secret));
      }
    }
  }
}

/// A confirmed target address alone never proves the original account's
/// identity. Require the reviewed UUID for reuse. A reservation recovers a
/// successful Auth creation whose response was lost before the DB commit.
Future<String?> _user(
  Connection db,
  GoTrueAdminApi? admin,
  String project,
  Json row,
  bool apply,
  bool pendingOtp,
) async {
  final uid = _str(row['uid']), email = _str(row['email']).trim().toLowerCase();
  final approved = row['supabaseId'];
  if (pendingOtp && approved != null) return null;
  final args = [project, uid];
  final mapped = await db.execute(
    r'''select reservation,user_id,provisioned from private.firebase_users
    where project=$1 and firebase_uid=$2''',
    parameters: args,
  );
  String? reservation = mapped.firstOrNull?[0] as String?;
  final previous = mapped.firstOrNull?[1] as String?;
  final candidates = await db.execute(
    r'''select id, (banned_until is null or banned_until<=now()) and not coalesce(is_anonymous,false),
    raw_app_meta_data->>'genuineci_import', email_confirmed_at is not null from auth.users
    where lower(email)=$1 and deleted_at is null''',
    parameters: [email],
  );
  String? id;
  bool created = false;
  if (candidates.isNotEmpty) {
    if (candidates.length != 1 || candidates.single[1] != true) return null;
    id = candidates.single[0] as String;
    created = reservation != null && candidates.single[2] == reservation;
    // A user may have completed OTP since the first attempt. Still require
    // proof this exact reservation created the account, even on replay.
    if (pendingOtp) {
      if (!created ||
          (previous == null && candidates.single[3] == true) ||
          (previous != null && mapped.single[2] != true)) {
        return null;
      }
    } else if (candidates.single[3] != true) {
      return null;
    }
    if (previous != null) {
      return previous == id && (approved == null || approved == id) ? id : null;
    }
    if ((approved != null && approved != id) ||
        (approved == null && !created)) {
      return null;
    }
    if ((await db.execute(
      r'select 1 from private.firebase_users where user_id=$1',
      parameters: [id],
    )).isNotEmpty) {
      return null;
    }
  } else if (previous != null || approved != null) {
    return null;
  }
  if (!apply) return id ?? 'pending';
  if (reservation == null) {
    final result = await db.execute(
      r'''insert into private.firebase_users(project,firebase_uid)
      values ($1,$2) on conflict(project,firebase_uid) do nothing returning reservation''',
      parameters: args,
    );
    if (result.isEmpty) return null;
    reservation = result.single[0] as String;
  }
  if (id == null) {
    final response = await admin!.createUser(
      AdminUserAttributes(
        email: email,
        emailConfirm: !pendingOtp,
        appMetadata: {'genuineci_import': reservation},
      ),
    );
    id = response.user!.id;
    created = true;
  }
  final linked = await db.execute(
    r'''with account as (
      select id,raw_app_meta_data from auth.users
      where id=$2 and lower(email)=$3 and deleted_at is null
        and case when $5 then $4 and email_confirmed_at is null else email_confirmed_at is not null end
        and not coalesce(is_anonymous,false) and (banned_until is null or banned_until<=now())
      for share
    )
    update private.firebase_users m set user_id=u.id,provisioned=$4
    from account u where m.reservation=$1 and m.user_id is null
    and (not $4 or u.raw_app_meta_data->>'genuineci_import'=m.reservation::text)
    returning user_id''',
    parameters: [reservation, id, email, created, pendingOtp],
  );
  return linked.isEmpty ? null : id;
}

Future<void> _history(
  TxSession tx,
  String project,
  String teamId,
  Json job,
) async {
  final started = DateTime.parse(job['startedAt'] as String);
  final finished = DateTime.parse(job['finishedAt'] as String);
  final status = job['status'];
  final build = await tx.execute(
    r'''insert into public.build_jobs(team_id,status,created_at,finished_at,
    run_number,workflow_name,repository_full_name,branch,head_sha,pull_request_number)
    values($1,$2,$3,$4,$5,$6,$7,$8,$9,$10) returning id''',
    parameters: [
      teamId,
      status,
      started,
      finished,
      job['number'],
      job['workflow'],
      job['repository'],
      job['branch'],
      job['headSha'],
      job['pullNumber'],
    ],
  );
  final id = build.single[0];
  await tx.execute(
    r'''insert into private.firebase_jobs(project,firebase_job_id,job_id,team_id)
    values($1,$2,$3,$4)''',
    parameters: [project, job['id'], id, teamId],
  );
  if (status == 'skipped') return;
  final run = await tx.execute(
    r'''insert into public.build_runs(team_id,job_id,status,started_at,finished_at)
    values($1,$2,$3,$4,$5) returning id''',
    parameters: [teamId, id, status, started, finished],
  );
  final runId = run.single[0];
  final step = await tx.execute(
    r'''insert into public.build_steps(team_id,run_id,position,status,started_at,finished_at)
    values($1,$2,1,$3,$4,$5) returning id''',
    parameters: [teamId, runId, status, started, finished],
  );
  // The destination purge job uses created_at + 14 days. Never extend the
  // source retention period by starting a fresh clock on the day of import.
  const retention = Duration(days: 14);
  var retainedFrom = finished;
  if (job['logsExpireAt'] != null) {
    final oldest = DateTime.parse(
      job['logsExpireAt'] as String,
    ).subtract(retention);
    if (oldest.isBefore(retainedFrom)) retainedFrom = oldest;
  }
  if (!retainedFrom.add(retention).isAfter(DateTime.now().toUtc())) return;
  var seq = 0;
  for (final line in _rows(job['logs'] ?? [])) {
    final entries = [
      {'stream': line['stream'], 'text': line['text']},
    ];
    await tx.execute(
      r'''insert into public.build_log_chunks(team_id,run_id,step_id,sequence,entries,created_at)
      values($1,$2,$3,$4,$5::jsonb,$6)''',
      parameters: [
        teamId,
        runId,
        step.single[0],
        ++seq,
        TypedValue(Type.jsonb, entries),
        retainedFrom,
      ],
    );
  }
}

Future<void> _team(
  TxSession tx,
  String project,
  Json team,
  Map<String, String> users,
  Map<String, String> emails,
  Json values,
  Set<String> pending,
) async {
  final row = await tx.execute(
    r'insert into public.teams(name) values($1) returning id',
    parameters: [team['name']],
  );
  final teamId = row.single[0] as String;
  await tx.execute(
    r'''insert into private.firebase_teams(project,firebase_team_id,team_id,manifest_digest)
    values($1,$2,$3,$4)''',
    parameters: [project, team['id'], teamId, _digest(team)],
  );
  final uids = (team['members'] as List).cast<String>();
  for (final uid in uids) {
    final membership = await tx.execute(
      r'''insert into public.team_members(team_id,user_id)
      select $1,u.id from auth.users u join private.firebase_users f on f.user_id=u.id
        where u.id=$2 and lower(u.email)=$3 and f.project=$4 and f.firebase_uid=$5
        and case when $6 then f.provisioned and u.raw_app_meta_data->>'genuineci_import'=f.reservation::text
          else u.email_confirmed_at is not null end
        and u.deleted_at is null and (u.banned_until is null or u.banned_until<=now())
        and not coalesce(u.is_anonymous,false)
        for share of u,f returning user_id''',
      parameters: [
        teamId,
        users[uid],
        emails[uid],
        project,
        uid,
        pending.contains(uid),
      ],
    );
    _check(membership.length == 1);
  }
  final repos = _rows(team['repositories']);
  for (final r in repos) {
    final key = [r['host'], r['appId'], r['repositoryId']];
    await tx.execute(
      r'''insert into public.github_repositories(host,app_id,repository_id,team_id,
       installation_id,owner_id,full_name,default_branch,needs_authorization)
       values($1,$2,$3,$4,$5,$6,$7,$8,true)''',
      parameters: [
        ...key,
        teamId,
        r['installationId'],
        r['ownerId'],
        r['name'],
        r['branch'],
      ],
    );
    // Ignore automatic enrollment until the operator has reconciled and
    // explicitly switched this team. Reauthorization alone cannot start CI.
    await tx.execute(
      r'''update public.github_repositories set linux_ci=false,linux_workflows='{}',
       macos_workflows='{}' where host=$1 and app_id=$2 and repository_id=$3''',
      parameters: key,
    );
  }
  for (final secret in _rows(team['secrets'])) {
    final result = await tx.execute(
      r'''select private.manage_team_secret($1,$2,'create',null,$3,$4)''',
      parameters: [
        users[uids.first],
        teamId,
        secret['name'],
        values[secret['ref']],
      ],
    );
    if (secret['scope'] != 'team') {
      final repo = repos.singleWhere((r) => r['name'] == secret['repository']);
      await tx.execute(
        r'''insert into private.delivery_secrets(secret_id,host,app_id,repository_id,workflows,event,production_branch)
        values($1,$2,$3,$4,$5::text[],$6,$7)''',
        parameters: [
          result.single[0],
          repo['host'],
          repo['appId'],
          repo['repositoryId'],
          (secret['workflows'] as List).cast<String>(),
          secret['scope'],
          secret['scope'] == 'hosting' ? secret['branch'] : null,
        ],
      );
    }
  }
  await tx.execute(
    r'insert into private.build_number_floors(team_id,first_number) values($1,$2)',
    parameters: [teamId, (team['lastRunNumber'] as int) + 1],
  );
  for (final history in _rows(team['history'] ?? [])) {
    await _history(tx, project, teamId, history);
  }
}

/// Process one reviewed project. Each team is atomic; quarantined rows are
/// reported only by index. Auth reservations intentionally survive rollbacks.
Future<Report> migrate(
  Json envelope,
  Connection db, {
  GoTrueAdminApi? admin,
  bool apply = false,
}) async {
  _check(!apply || admin != null);
  final manifest = envelope['manifest'] as Json;
  final secrets = (envelope['secrets'] ?? <String, dynamic>{}) as Json;
  _check(manifest['version'] == 1);
  final project = _str(manifest['project']);
  final references = FirebaseSecretReferences(project);
  final users = _rows(manifest['users']);
  final pending = reviewedPendingOtpUids(envelope, users);
  final teams = _rows(manifest['teams']);
  final counts = <String, int>{};
  void count(String key) => counts[key] = (counts[key] ?? 0) + 1;
  for (final row in users) {
    _check(
      row.keys.every(
        {'uid', 'email', 'emailVerified', 'disabled', 'supabaseId'}.contains,
      ),
    );
    count('uid:${_str(row['uid'])}');
    count('email:${(row['email'] as String? ?? '').trim().toLowerCase()}');
  }
  for (final team in teams) {
    _validateTeam(team, secrets, references, apply);
    count('team:${_str(team['id'])}');
    for (final r in _rows(team['repositories'])) {
      count('repo:${r['host']}:${r['appId']}:${r['repositoryId']}');
    }
    for (final j in _rows(team['history'] ?? [])) {
      count('job:${j['id']}');
    }
  }
  final report = Report();
  final ids = <String, String>{};
  final emails = <String, String>{};
  for (final (i, row) in users.indexed) {
    final uid = _str(row['uid']),
        email = (row['email'] as String? ?? '').trim().toLowerCase();
    final pendingOtp = pending.contains(uid);
    if ((!pendingOtp && row['emailVerified'] != true) ||
        row['disabled'] != false ||
        email.length > 320 ||
        !_email.hasMatch(email) ||
        counts['uid:$uid'] != 1 ||
        counts['email:$email'] != 1 ||
        (row['supabaseId'] != null &&
            !_uuid.hasMatch(_str(row['supabaseId'])))) {
      report.quarantine.add('users[$i] unavailable or ambiguous');
      continue;
    }
    final id = await _user(db, admin, project, row, apply, pendingOtp);
    if (id == null) {
      report.quarantine.add('users[$i] identity conflict');
      continue;
    }
    ids[uid] = id;
    emails[uid] = email;
    report.accounts++;
  }
  for (final (i, team) in teams.indexed) {
    final id = _str(team['id']);
    if (counts['team:$id'] != 1 ||
        _rows(team['repositories']).any(
          (r) =>
              counts['repo:${r['host']}:${r['appId']}:${r['repositoryId']}'] !=
              1,
        ) ||
        _rows(
          team['history'] ?? [],
        ).any((j) => counts['job:${j['id']}'] != 1) ||
        !(team['members'] as List).every(ids.containsKey)) {
      report.quarantine.add('teams[$i] ambiguous team or missing identity');
      continue;
    }
    final mapped = await db.execute(
      r'''select manifest_digest,t.id from private.firebase_teams f
      left join public.teams t on f.team_id=t.id where project=$1 and firebase_team_id=$2''',
      parameters: [project, id],
    );
    if (mapped.isNotEmpty) {
      if (mapped.single[0] != _digest(team) || mapped.single[1] == null) {
        report.quarantine.add('teams[$i] target removed or snapshot changed');
      } else {
        report.replayed++;
      }
      continue;
    }
    var collision = false;
    for (final r in _rows(team['repositories'])) {
      if ((await db.execute(
        r'''select 1 from public.github_repositories
        where host=$1 and app_id=$2 and repository_id=$3''',
        parameters: [r['host'], r['appId'], r['repositoryId']],
      )).isNotEmpty) {
        collision = true;
      }
    }
    if (collision) {
      report.quarantine.add('teams[$i] existing repository');
      continue;
    }
    if (apply) {
      try {
        await db.runTx(
          (tx) => _team(tx, project, team, ids, emails, secrets, pending),
        );
      } on ServerException catch (e) {
        if (!{'23505', '23514', '23503', '22023', '54000'}.contains(e.code)) {
          rethrow;
        }
        report.quarantine.add(
          'teams[$i] target constraint or credential policy',
        );
        continue;
      }
    }
    report.teams++;
    report.credentials += _rows(team['secrets']).length;
    report.jobs += _rows(team['history'] ?? []).length;
    report.reauthorize += _rows(team['repositories']).length;
  }
  return report;
}

Future<void> main(List<String> args) async {
  final apply = args.length == 1 && args.single == '--apply';
  if (!apply && args.isNotEmpty) {
    stderr.writeln(
      'Usage: dart run tool/migration/import.dart [--apply] < reviewed-input',
    );
    exitCode = 64;
    return;
  }
  final httpClient = http.Client();
  Connection? db;
  try {
    final env = Platform.environment;
    final dbUrl = env['MIGRATION_DB_URL']!;
    const local = {'127.0.0.1', '::1', 'localhost'};
    _check(local.contains(Uri.parse(dbUrl).host));
    final data = jsonDecode(await stdin.transform(utf8.decoder).join()) as Json;
    db = await Connection.openFromUrl(dbUrl);
    GoTrueAdminApi? admin;
    if (apply) {
      final auth = env['MIGRATION_AUTH_URL']!;
      final uri = Uri.parse(auth);
      _check(
        local.contains(uri.host) &&
            {'http', 'https'}.contains(uri.scheme) &&
            uri.userInfo.isEmpty &&
            !uri.hasQuery &&
            !uri.hasFragment,
      );
      final bearer = env['MIGRATION_AUTH_SERVICE_KEY']!;
      admin = GoTrueAdminApi(
        auth,
        headers: {
          'Authorization': 'Bearer $bearer',
          'apikey': env['MIGRATION_API_KEY'] ?? bearer,
        },
        httpClient: httpClient,
      );
    }
    final report = await migrate(
      data.containsKey('dataConnect') ? fromFirebase(data) : data,
      db,
      admin: admin,
      apply: apply,
    );
    stdout.writeln(jsonEncode(report.json(apply)));
    if (report.quarantine.isNotEmpty) exitCode = 2;
  } on Object {
    // SDK and SQL exceptions can contain raw statements, addresses or values.
    stderr.writeln(
      'Import stopped. Review the document and local configuration. '
      'Previously committed teams and Auth reservations can be resumed.',
    );
    exitCode = 1;
  } finally {
    httpClient.close();
    await db?.close();
  }
}
