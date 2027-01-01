import 'package:http/http.dart' as http;

import '../auth/cloud_profile.dart';
import '../auth/supabase_api.dart';
import '../credential_store/credential_config.dart';

/// A message safe to return to an MCP client.
class BuildReadException implements Exception {
  const BuildReadException(this.message);
  final String message;
}

String _status(String value) => switch (value) {
  'running' => 'IN_PROGRESS',
  'succeeded' => 'SUCCESS',
  'failed' => 'FAILURE',
  _ => value.toUpperCase(),
};

class BuildApi {
  BuildApi(AuthProfile profile, http.Client client)
    : _api = SupabaseApi(profile, client);

  final SupabaseApi _api;
  String get _team => _api.profile.teamId;
  String dashboardUrl(String job) {
    final base = supabaseUri(_api.profile, '/');
    final dashboard = isCloudSupabase(_api.profile)
        ? Uri.https('dashboard.openci.org', '/')
        : base;
    return dashboard.replace(queryParameters: {'build': job}).toString();
  }

  Future<List<Map<String, dynamic>>> find({
    required String origin,
    required String repository,
    required int? pull,
    required String? commit,
    required int offset,
  }) async {
    final uri = Uri.parse(origin);
    if (uri.path.isNotEmpty) {
      throw const BuildReadException(
        'Use the GitHub host and owner/repository.',
      );
    }
    final rows =
        await _api.request(
              '/rest/v1/rpc/find_build_jobs',
              body: {
                'p_team_id': _team,
                'p_host': uri.authority,
                'p_repository': repository,
                'p_pull_number': pull,
                'p_commit_sha': commit,
                'p_offset': offset,
              },
            )
            as List;
    return [
      for (final row in rows)
        {
          'job_id': row['job_id'],
          'workflow': row['workflow'],
          'commit_sha': row['commit_sha'],
          'status': _status(row['status'] as String),
          'latest_run_id': row['latest_run_id'],
          // Supabase retries have a new, immutable job ID.
          'retry_count': 0,
        },
    ];
  }

  Future<Map<String, dynamic>> _job(String id, String fields) async {
    final rows =
        await _api.request(
              '/rest/v1/build_jobs',
              query: {
                'select': 'id,team_id,status,$fields',
                'id': 'eq.$id',
                'team_id': 'eq.$_team',
                'limit': '1',
              },
            )
            as List;
    final row = rows.singleOrNull;
    if (row == null || row['id'] != id || row['team_id'] != _team) {
      throw const BuildReadException(
        'Job not found in the active OpenCI team.',
      );
    }
    return row as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> retryInTeam(String id, int count) =>
      _mutate(id, count, retry: true);

  Future<Map<String, dynamic>> cancelBuildJob({
    required String jobId,
    required int expectedRetryCount,
  }) => _mutate(jobId, expectedRetryCount, retry: false);

  Future<Map<String, dynamic>> _mutate(
    String id,
    int count, {
    required bool retry,
  }) async {
    if (count != 0) {
      throw const BuildReadException('Refresh the job with find_jobs.');
    }
    final job = await _job(id, 'cancel_requested_at');
    if (!retry &&
        (job['status'] == 'cancelled' || job['cancel_requested_at'] != null)) {
      return _result(
        id,
        job['status'] == 'cancelled' ? 'CANCELLED' : 'CANCEL_REQUESTED',
      );
    }
    final result = await _api.request(
      retry ? '/rest/v1/rpc/retry_build' : '/rest/v1/rpc/cancel_build',
      body: {'p_job_id': id},
    );
    if (retry && result is String && result.isNotEmpty) {
      return _result(result, 'QUEUED');
    }
    if (!retry && result == true) return _result(id, 'CANCEL_REQUESTED');
    throw const BuildReadException('Job changed. Refresh it with find_jobs.');
  }

  Map<String, dynamic> _result(String id, String status) => {
    'job_id': id,
    'status': status,
    'retry_count': 0,
    'dashboard_url': dashboardUrl(id),
  };

  Future<Map<String, dynamic>> job(String id) async {
    final row = await _job(id, 'workflow_name,head_sha,build_runs(id)');
    final runs = row['build_runs'];
    final run = runs is List ? runs.singleOrNull : runs;
    return {
      'teamId': _team,
      'status': _status(row['status'] as String),
      'workflowName': row['workflow_name'],
      'commitSha': row['head_sha'],
      'latestRunId': run?['id'],
    };
  }

  Future<Map<String, dynamic>> logState(String jobId, String runId) async {
    final rows =
        await _api.request(
              '/rest/v1/build_runs',
              query: {
                'select':
                    'id,status,finished_at,build_steps(id,status,position,build_log_chunks(count))',
                'team_id': 'eq.$_team',
                'job_id': 'eq.$jobId',
                'id': 'eq.$runId',
                'build_steps.order': 'position.asc',
              },
            )
            as List;
    final run = rows.singleOrNull;
    if (run == null || run['id'] != runId) {
      throw const BuildReadException('Run not found for this job and team.');
    }
    final steps = run['build_steps'] as List;
    var count = 0;
    for (final step in steps) {
      final total = (step['build_log_chunks'] as List).firstOrNull;
      if (total != null) count += total['count'] as int;
    }
    return {
      'status': _status(run['status'] as String),
      'lastLogSequence': count,
      if (count == 0 && run['finished_at'] is String)
        'logsExpireAt': DateTime.parse(
          run['finished_at'] as String,
        ).add(const Duration(days: 14)).toIso8601String(),
      'allSteps': [
        for (final step in steps)
          {
            'stepId': step['id'],
            'status': _status(step['status'] as String),
            'name': 'Step ${step['position']}',
          },
      ],
    };
  }

  // Chunk numbers start at 1 for each step. The MCP cursor uses the ordered
  // chunk number across all steps, then a UTF-16 offset within that chunk.
  Future<List<Map<String, dynamic>>> logs(
    String runId,
    int after,
    int limit,
  ) async {
    final rows =
        await _api.request(
              '/rest/v1/build_log_chunks',
              query: {
                'select': 'step_id,entries,build_steps!inner(position)',
                'team_id': 'eq.$_team',
                'run_id': 'eq.$runId',
                'order': 'build_steps(position).asc,sequence.asc',
                'offset': '$after',
                'limit': '$limit',
              },
            )
            as List;
    final entries = <Map<String, dynamic>>[];
    for (final (index, chunk) in rows.indexed) {
      var start = 0;
      for (final entry in chunk['entries'] as List) {
        final text = entry['text'] as String;
        entries.add({
          'sequence': after + index + 1,
          'stepId': chunk['step_id'],
          'message': text,
          'stream': entry['stream'],
          'start': start,
        });
        start += text.length;
      }
    }
    return entries;
  }
}
