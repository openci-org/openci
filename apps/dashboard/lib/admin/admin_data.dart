import 'package:supabase_flutter/supabase_flutter.dart';

List<T> _rows<T>(Object? rows, T Function(Map<String, dynamic>) parse) =>
    (rows as List)
        .cast<Map<String, dynamic>>()
        .map(parse)
        .toList(growable: false);

/// Read authorization on the server. Older installations and offline clients
/// must still be able to open the team screen.
Future<bool> isPlatformAdmin(SupabaseClient client) async {
  try {
    return await client.rpc<bool>('is_platform_admin');
  } catch (_) {
    return false;
  }
}

class AdminData {
  AdminData.fromJson(Map<String, dynamic> json)
    : now = DateTime.parse(json['now']),
      runs = _rows(json['runs'], AdminRun.fromJson),
      users = _rows(json['users'], AdminUser.fromJson),
      usage = _rows(json['usage'], TeamUsage.fromJson),
      unverified = json['unverified'],
      unverifiedStale = json['unverifiedStale'],
      preferences = Map<String, bool>.from(json['preferences']);

  final DateTime now;
  final List<AdminRun> runs;
  final List<AdminUser> users;
  final List<TeamUsage> usage;
  final int unverified;
  final int unverifiedStale;
  final Map<String, bool> preferences;

  DateTime get japan => now.toUtc().add(const Duration(hours: 9));

  int get stale => users
      .where(
        (user) =>
            user.stage != 'complete' &&
            now.difference(user.progressAt).inHours >= 24,
      )
      .length;

  late final histories = _group(
    runs,
    (r) => (r.teamId, r.repository, r.workflow),
  );

  // The RPC orders completed attempts newest first. A success or a different
  // failing step ends the streak even if the workflow name hasn't changed.
  late final follow = histories.values
      .map(AdminIncident.new)
      .where((item) => item.failures.isNotEmpty)
      .toList();

  List<AdminRun> history(AdminRun run) =>
      histories[(run.teamId, run.repository, run.workflow)]!
          .skipWhile((r) => r.id != run.id)
          .toList();
}

Map<K, List<V>> _group<K, V>(List<V> rows, K Function(V) key) {
  final result = <K, List<V>>{};
  for (final value in rows) {
    (result[key(value)] ??= []).add(value);
  }
  return result;
}

class AdminIncident {
  AdminIncident(this.history);
  final List<AdminRun> history;
  AdminRun get latest => history.first;
  bool get recovered => latest.success;
  late final failures = _failures();

  List<AdminRun> _failures() {
    final attempts = history.skip(recovered ? 1 : 0);
    final last = attempts.firstOrNull;
    if (last == null || last.success) return [];
    if (last.step == null) return [last];
    return attempts
        .takeWhile((r) => !r.success && r.step == last.step)
        .toList();
  }

  bool get contacted => failures.any((r) => r.contacted);
}

class AdminRun {
  AdminRun.fromJson(Map<String, dynamic> row)
    : id = row['id'],
      attempt = row['attempt'],
      teamId = row['teamId'],
      team = row['team'],
      name = row['name'],
      email = row['email'],
      repository = row['repository'],
      workflow = row['workflow'],
      number = row['number'],
      status = row['status'],
      step = row['step'],
      exitCode = row['exitCode'],
      time = DateTime.parse(row['time']).toLocal(),
      contacted = row['contacted'];

  final String id, teamId, team, repository, workflow, status;
  final String? name, email;
  final int? number, step, exitCode, attempt;
  final DateTime time;
  final bool contacted;
  bool get success => status == 'succeeded';
  String get owner => name ?? team;
  String get label => number == null ? workflow : '$workflow  #$number';
}

class AdminUser {
  AdminUser.fromJson(Map<String, dynamic> row)
    : id = row['id'],
      name = row['name'],
      email = row['email'],
      team = row['team'] ?? '',
      stage = row['stage'],
      registeredAt = DateTime.parse(row['registeredAt']),
      progressAt = DateTime.parse(row['progressAt']),
      contacted = row['contacted'];
  final String id, name, email, team, stage;
  final DateTime registeredAt, progressAt;
  final bool contacted;
}

class TeamUsage {
  TeamUsage.fromJson(Map<String, dynamic> row)
    : id = row['teamId'],
      name = row['team'],
      members = row['members'],
      credit = row['credit'],
      linux = row['linux'],
      macos = row['macos'],
      amount = row['amount'],
      credits = _rows(
        row['credits'] ?? [],
        (json) => (
          time: DateTime.parse(
            json['time'],
          ).toUtc().add(const Duration(hours: 9)),
          amount: json['amount'] as int,
        ),
      ),
      breakdown = _rows(row['breakdown'], UsageLine.fromJson);
  final String id, name;
  final int members, credit, linux, macos;
  final num amount;
  final List<UsageLine> breakdown;
  final List<({DateTime time, int amount})> credits;
}

class UsageLine {
  UsageLine.fromJson(Map<String, dynamic> row)
    : name = row['name'],
      repository = row['repository'],
      linux = row['linux'],
      macos = row['macos'];
  final String? name;
  final String repository;
  final num linux, macos;
}
