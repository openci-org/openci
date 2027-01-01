// Operator-only. Read a reviewed team snapshot from stdin and never print it.
import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

typedef _Json = Map<String, dynamic>;

enum Cutover { activate, rollback }

// Only fixed diagnostics produced here may reach the operator.
class _Blocked extends FormatException {
  const _Blocked(super.message);
}

void _require(bool ok, String reason) {
  if (!ok) throw _Blocked(reason);
}

String _text(Object? value) {
  _require(value is String && value.trim().isNotEmpty, 'Missing identity');
  return value as String;
}

int _id(Object? value) {
  _require(
    value is int && value > 0 && value <= 9007199254740991,
    'Invalid GitHub ID',
  );
  return value as int;
}

List<String> _workflows(Object? input) {
  _require(input is List, 'Both workflow lists are required');
  final paths = (input as List).map(_text).toList();
  final path = RegExp(r'^(genuineci|openci)/(?:[\w-]+/)*[\w.-]+\.dart$');
  _require(paths.every(path.hasMatch), 'Expected explicit workflow paths');
  return paths;
}

Future<void> cutover(
  Connection db,
  Map<String, dynamic> input,
  Cutover action, {
  bool apply = false,
}) async {
  final activate = action == Cutover.activate;
  _require(
    !activate || !apply || input['legacyDisabled'] == true,
    'Confirm legacy CI stopped and drained before activation',
  );
  final team = _text(input['teamId']);
  final repos = (input['repositories'] as List).cast<_Json>();
  _require(repos.isNotEmpty, 'No repositories approved');
  await db.runTx((tx) async {
    await tx.execute("set local lock_timeout='5s'");
    // Serialize retries, Golden starts and membership changes. The strong team
    // lock also prevents new repositories joining via the team foreign key.
    final ledger = await tx.execute(
      r'''
      select f.imported_at from private.firebase_teams f
      join public.teams t on t.id=f.team_id
      where f.project=$1 and f.firebase_team_id=$2 and f.team_id=$3
        and exists (select from public.team_members where team_id=t.id)
      for update of t''',
      parameters: [
        _text(input['project']),
        _text(input['firebaseTeamId']),
        team,
      ],
    );
    _require(ledger.length == 1, 'Imported team not found');
    // The webhook locks this same row before recording a delivery. Lock every
    // repository before checking outstanding work, including exhausted retries.
    final locked = await tx.execute(
      r'''
      select repository_id from public.github_repositories
      where team_id=$1 order by host,app_id,repository_id for update''',
      parameters: [team],
    );
    _require(locked.length == repos.length, 'Review all team repositories');
    final pending = await tx.execute(
      r'''
      select 1 where
        exists (select from public.build_jobs where team_id=$1 and status in ('queued','running'))
        or exists (select from private.build_requests where team_id=$1)
        or exists (select from private.github_events where team_id=$1 and due is not null)
        or exists (select from private.github_builds b join private.github_events e using(delivery_id)
                   where e.team_id=$1 and b.due is not null)''',
      parameters: [team],
    );
    _require(pending.isEmpty, 'Drain jobs, VM cleanup, deliveries and Checks');

    final seen = <(String, int, int)>{};
    for (final repo in repos) {
      final host = _text(repo['host']);
      final app = _id(repo['appId']);
      final id = _id(repo['repositoryId']);
      _require(seen.add((host, app, id)), 'Duplicate repository');
      final linux = _workflows(repo['linuxWorkflows']);
      final macos = _workflows(repo['macosWorkflows']);
      final paths = [...linux, ...macos];
      _require(
        !repo.containsKey('paused') || repo['paused'] is bool,
        'Expected a boolean paused flag',
      );
      final paused = repo['paused'] == true;
      _require(
        paused == paths.isEmpty,
        'Only explicitly paused repositories must have no workflow paths',
      );
      _require(
        paths.toSet().length == paths.length &&
            paths.map((path) => path.split('/').first).toSet().length <= 1,
        'Use unique paths under one workflow root per repository',
      );
      final key = [team, host, app, id];
      final match = await tx.execute(
        r'''
        select 1 from public.github_repositories
        where team_id=$1 and host=$2 and app_id=$3 and repository_id=$4
          and owner_id=$5 and installation_id=$6 and full_name=$7 and default_branch=$8
          and linux_ci=$9 and linux_workflows=$10::text[] and macos_workflows=$11::text[]
          and (not $12 or (not needs_authorization and verified_at>$13))''',
        parameters: [
          ...key,
          _id(repo['ownerId']),
          _id(repo['installationId']),
          _text(repo['name']),
          _text(repo['branch']),
          !activate && !paused,
          activate ? <String>[] : linux,
          activate ? <String>[] : macos,
          activate,
          ledger.single[0],
        ],
      );
      _require(
        match.length == 1,
        'Review GitHub identity, authorization or grants',
      );
      // Keep a reviewed pause unchanged. Rollback revokes all authorizations.
      if (apply && !(activate && paused)) {
        final updated = await tx.execute(
          r'''
          update public.github_repositories
          set linux_ci=$5,linux_workflows=$6::text[],macos_workflows=$7::text[],
            needs_authorization=not $5
          where team_id=$1 and host=$2 and app_id=$3 and repository_id=$4
          returning repository_id''',
          parameters: [
            ...key,
            activate,
            activate ? linux : <String>[],
            activate ? macos : <String>[],
          ],
        );
        _require(updated.length == 1, 'Repository update blocked');
      }
    }
  });
}

Future<void> main(List<String> args) async {
  if (args.isEmpty ||
      !Cutover.values.any((a) => a.name == args.first) ||
      !(args.length == 1 || (args.length == 2 && args.last == '--apply'))) {
    stderr.writeln(
      'Usage: dart run tool/migration/cutover.dart activate|rollback [--apply] < review.json',
    );
    exitCode = 64;
    return;
  }
  Connection? db;
  try {
    final url = Platform.environment['MIGRATION_DB_URL']!;
    _require(
      {'127.0.0.1', '::1', 'localhost'}.contains(Uri.parse(url).host),
      'Local DB required',
    );
    final input =
        jsonDecode(await stdin.transform(utf8.decoder).join()) as _Json;
    final action = Cutover.values.byName(args.first);
    final apply = args.length == 2;
    db = await Connection.openFromUrl(url);
    await cutover(db, input, action, apply: apply);
    stdout.writeln(
      jsonEncode({
        'mode': apply ? 'apply' : 'dry-run',
        'action': action.name,
        'repositories': (input['repositories'] as List).length,
      }),
    );
  } on _Blocked catch (error) {
    stderr.writeln('Cutover stopped. ${error.message}.');
    exitCode = 1;
  } on Object {
    // Never print a driver error, the operator document or a connection string.
    stderr.writeln(
      'Cutover stopped. Check the review, authorization, queue and local database state.',
    );
    exitCode = 1;
  } finally {
    await db?.close();
  }
}
