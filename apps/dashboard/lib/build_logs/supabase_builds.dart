import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

typedef BuildStep = ({
  String id,
  int position,
  String status,
  int? exitCode,
  DateTime? started,
  DateTime? finished,
});
typedef BuildPreview = ({Uri url, DateTime expiresAt});

class BuildJob {
  BuildJob(Map<String, dynamic> row)
    : id = row['id'],
      status = row['status'],
      cancelling = row['cancel_requested_at'] != null,
      repository = row['repository_full_name'],
      name = row['workflow_name'] ?? row['id'],
      branch = row['branch'],
      pullRequest = row['pull_request_number'],
      runNumber = row['run_number'],
      sha = row['head_sha'],
      created = DateTime.parse(row['created_at']).toLocal(),
      finished = _timestamp(row['finished_at']);

  final String id, status, name;
  final String? repository, branch, sha;
  final int? pullRequest, runNumber;
  final DateTime created;
  final DateTime? finished;
  final bool cancelling;
  bool get active => status == 'queued' || status == 'running';
}

DateTime? _timestamp(String? value) =>
    value == null ? null : DateTime.tryParse(value)?.toLocal();

typedef BuildDetail = ({BuildJob job, List<BuildStep> steps});
typedef LogPage = ({int? before, List<Map<String, dynamic>> entries});

class SupabaseBuilds {
  SupabaseBuilds(this._client, this._teamId);

  // GitHub links contain only the job ID. RLS resolves its team for members.
  static Future<SupabaseBuilds?> forJob(
    SupabaseClient client,
    String id,
  ) async {
    final row = await client
        .from('build_jobs')
        .select('team_id')
        .eq('id', id)
        .maybeSingle();
    return row == null
        ? null
        : SupabaseBuilds(client, row['team_id'] as String);
  }

  final SupabaseClient _client;
  final String _teamId;
  static const _fields =
      'id,status,cancel_requested_at,repository_full_name,workflow_name,'
      'branch,pull_request_number,head_sha,created_at,finished_at,run_number';

  Stream<List<BuildJob>> recent() => _watch(() async {
    final rows = await _client
        .from('build_jobs')
        .select(_fields)
        .eq('team_id', _teamId)
        .order('created_at')
        .limit(50);
    return rows.map(BuildJob.new).toList();
  });

  Stream<BuildDetail> detail(String id) => _watch(() async {
    final row = await _client
        .from('build_jobs')
        .select(
          '$_fields,build_runs(build_steps(id,position,status,exit_code,started_at,finished_at))',
        )
        .eq('team_id', _teamId)
        .eq('id', id)
        .single();
    // PostgREST embeds a to-one relationship as an object. A composite
    // foreign key can also return a list even with a unique job_id.
    final runs = row['build_runs'];
    final run = runs is List ? runs.singleOrNull : runs;
    final steps = <BuildStep>[
      for (final step in run?['build_steps'] ?? [])
        (
          id: step['id'] as String,
          position: step['position'] as int,
          status: step['status'] as String,
          exitCode: step['exit_code'] as int?,
          started: _timestamp(step['started_at']),
          finished: _timestamp(step['finished_at']),
        ),
    ]..sort((a, b) => a.position.compareTo(b.position));
    return (job: BuildJob(row), steps: steps);
  }, done: (detail) => !detail.job.active);

  Future<BuildPreview?> preview(String id) async {
    final row = await _client.rpc<Map<String, dynamic>?>(
      'build_preview',
      params: {'p_job_id': id},
    );
    if (row case {'url': final String link, 'expiresAt': final String date}) {
      final url = Uri.tryParse(link);
      final expiresAt = DateTime.tryParse(date)?.toLocal();
      if (url != null &&
          url.scheme == 'https' &&
          url.host.endsWith('.web.app') &&
          url.userInfo.isEmpty &&
          expiresAt != null &&
          expiresAt.isAfter(DateTime.now())) {
        return (url: url, expiresAt: expiresAt);
      }
    }
    return null;
  }

  Future<bool> cancel(String id) => _client.rpc<bool>(
    'cancel_build',
    params: {'p_job_id': id},
  );

  Future<String> retry(String id) => _client.rpc<String>(
    'retry_build',
    params: {'p_job_id': id},
  );

  // Realtime signals that new output is available. Read the durable sequence
  // from Postgres on every wake, including initial subscribe and reconnect.
  Stream<LogPage> logs(BuildStep step, {int? before}) {
    const pageSize = 16;
    final live = step.status == 'running' && before == null;
    final chunks = <Map<String, dynamic>>[];
    return _watch(
      () async {
        var query = _client
            .from('build_log_chunks')
            .select('sequence,entries')
            .eq('team_id', _teamId)
            .eq('step_id', step.id);
        if (before != null) query = query.lt('sequence', before);
        if (chunks.isNotEmpty) {
          query = query.gt('sequence', chunks.last['sequence']);
        }
        final rows = await query.order('sequence').limit(pageSize);
        chunks.addAll(rows.reversed);
        if (chunks.length > pageSize) {
          chunks.removeRange(0, chunks.length - pageSize);
        }
        final first = chunks.firstOrNull?['sequence'] as int?;
        return (
          before: first != null && first > 1 ? first : null,
          entries: [
            for (final chunk in chunks)
              ...(chunk['entries'] as List).cast<Map<String, dynamic>>(),
          ],
        );
      },
      done: (_) => !live,
      stepId: live ? step.id : null,
    );
  }

  // Serialize reloads so bursts of inserts don't race a slow snapshot.
  Stream<T> _watch<T>(
    Future<T> Function() read, {
    bool Function(T)? done,
    String? stepId,
  }) {
    late StreamController<T> controller;
    Timer? timer;
    RealtimeChannel? channel;
    var pending = false, busy = false, stopped = false;

    Future<void> load() async {
      if (stopped) return;
      pending = true;
      if (busy) return;
      busy = true;
      while (pending && !stopped) {
        pending = false;
        try {
          final snapshot = await read();
          if (stopped) return;
          controller.add(snapshot);
          if (done?.call(snapshot) == true) {
            unawaited(controller.close());
            break;
          }
        } catch (e, stack) {
          if (!stopped) controller.addError(e, stack);
        }
      }
      busy = false;
    }

    controller = StreamController(
      onListen: () {
        timer = Timer.periodic(const Duration(seconds: 5), (_) => load());
        unawaited(load());
        if (stepId == null) return;
        channel = _client
            .channel('logs-$stepId')
            .onPostgresChanges(
              event: PostgresChangeEvent.insert,
              schema: 'public',
              table: 'build_log_chunks',
              filter: PostgresChangeFilter(
                type: PostgresChangeFilterType.eq,
                column: 'step_id',
                value: stepId,
              ),
              callback: (_) => load(),
            )
            .subscribe((state, _) {
              if (state == RealtimeSubscribeStatus.subscribed) {
                unawaited(load());
              }
            });
      },
      onCancel: () async {
        stopped = true;
        timer?.cancel();
        if (channel case final current?) await _client.removeChannel(current);
      },
    );
    return controller.stream;
  }
}
