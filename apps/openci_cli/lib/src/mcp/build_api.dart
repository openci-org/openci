import 'dart:convert';

import 'package:http/http.dart' as http;

import '../auth/firebase_project_id.dart';
import '../credential_store/credential_config.dart';
import 'supabase_builds.dart';

/// A message safe to return to an MCP client.
class BuildReadException implements Exception {
  const BuildReadException(this.message);
  final String message;
}

class BuildQueryUnavailable extends BuildReadException {
  BuildQueryUnavailable(String operation)
    : super('The OpenCI connector does not yet provide $operation.');
}

class BuildApi {
  BuildApi(this.profile, this.client)
    : project = profile.isSupabase ? '' : firebaseProjectId(profile),
      supabase = profile.isSupabase ? SupabaseBuilds(profile, client) : null;

  final AuthProfile profile;
  final http.Client client;
  final String project;
  final SupabaseBuilds? supabase;

  String? dashboardUrl(String jobId) {
    if (supabase != null) return supabase!.dashboardUrl(jobId);
    if (project != 'openci-b1b91' || profile.firebaseAuthEmulatorHost != null) {
      return null;
    }
    return Uri(
      scheme: 'https',
      host: 'dashboard.openci.org',
      pathSegments: ['runs', jobId],
    ).toString();
  }

  Future<Map<String, dynamic>> query(
    String connector,
    String operation,
    Map<String, Object?> variables,
  ) => _execute('executeQuery', connector, operation, variables);

  Future<Map<String, dynamic>> retryInTeam(String id, int count) async {
    if (supabase == null) {
      final data = await query('builds', 'GetBuildJob', {'id': id});
      if (data['job']?['teamId'] != profile.teamId) {
        throw const BuildReadException(
          'Job not found in the active OpenCI team.',
        );
      }
    }
    final result = await retryBuildJob(jobId: id, expectedRetryCount: count);
    if (supabase != null) return result;
    if (result['retried'] != 1) {
      throw const BuildReadException('Refresh the job with find_jobs.');
    }
    return {
      'job_id': id,
      'status': 'QUEUED',
      'retry_count': count + 1,
      'dashboard_url': ?dashboardUrl(id),
    };
  }

  Future<Map<String, dynamic>> retryBuildJob({
    required String jobId,
    required int expectedRetryCount,
  }) =>
      supabase?.mutate(jobId, expectedRetryCount, retry: true) ??
      _execute('executeMutation', 'builds', 'RetryBuildJob', {
        'id': jobId,
        'expectedRetryCount': expectedRetryCount,
      });

  Future<Map<String, Object?>> cancelBuildJob({
    required String jobId,
    required int expectedRetryCount,
  }) async {
    if (supabase != null) {
      return supabase!.mutate(jobId, expectedRetryCount, retry: false);
    }
    final data = await _execute('executeMutation', 'builds', 'CancelBuildJob', {
      'teamId': profile.teamId,
      'id': jobId,
      'expectedRetryCount': expectedRetryCount,
    });
    if (data case {
      'cancelled': 0 || 1,
      'result': {
        'job': {
          'id': final id,
          'status': 'CANCELLED',
          'retryCount': final count,
        },
      },
    } when id == jobId && count == expectedRetryCount) {
      return {
        'job_id': jobId,
        'status': 'CANCELLED',
        'retry_count': expectedRetryCount,
        'dashboard_url': ?dashboardUrl(jobId),
      };
    }
    throw const BuildReadException(
      'OpenCI did not confirm cancellation. Check the job with find_jobs.',
    );
  }

  Future<Map<String, dynamic>> _execute(
    String rpcMethod,
    String connector,
    String operation,
    Map<String, Object?> variables,
  ) async {
    if (supabase != null) {
      throw const BuildReadException('Unsupported build operation.');
    }
    final service = project.startsWith('demo-')
        ? 'openci-b1b91-service'
        : '$project-service';
    final name =
        'projects/$project/locations/asia-northeast1/services/$service/connectors/$connector';
    final path = '/v1/$name:$rpcMethod';
    final uri = profile.firebaseAuthEmulatorHost == null
        ? Uri.https('firebasedataconnect.googleapis.com', path)
        : Uri.http('127.0.0.1:9399', path);
    final request = http.Request('POST', uri)
      ..followRedirects = false
      ..headers.addAll({
        'Content-Type': 'application/json',
        'X-Firebase-Auth-Token': profile.token,
      })
      ..body = jsonEncode({'operationName': operation, 'variables': variables});
    final response = await client
        .send(request)
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 20));
    if (response.statusCode == 401) {
      throw const BuildReadException('Sign in again with openci login.');
    }
    if (response.statusCode == 403) {
      throw const BuildReadException(
        'Access denied for the active OpenCI team.',
      );
    }
    if (response.statusCode == 404) {
      final body = jsonDecode(utf8.decode(response.bodyBytes));
      if (body case {
        'error': {'status': 'NOT_FOUND', 'message': final String message},
      } when message == 'operation "$operation" not found') {
        throw BuildQueryUnavailable(operation);
      }
    }
    if (response.statusCode != 200) {
      throw BuildReadException(
        'OpenCI could not run $operation (HTTP ${response.statusCode}).',
      );
    }
    final result = jsonDecode(utf8.decode(response.bodyBytes)) as Map;
    if (result['errors'] case final List errors when errors.isNotEmpty) {
      // GraphQL can return partial data alongside an authorization error.
      // Only relay known messages; raw backend errors may contain request data.
      for (final error in errors.whereType<Map>()) {
        final message = error['message'];
        if (message is String && message.contains('Team access denied')) {
          throw const BuildReadException(
            'Access denied for the active OpenCI team.',
          );
        }
        if (message is String && message.contains('Run not found')) {
          throw const BuildReadException(
            'Run not found for this job and team.',
          );
        }
        if (operation == 'CancelBuildJob' && message is String) {
          if (message.contains('Job not found in the active team')) {
            throw const BuildReadException(
              'Job not found in the active OpenCI team.',
            );
          }
          if (message.contains('Job changed or cannot be cancelled') ||
              message.contains(
                'The executor has already recorded the result',
              )) {
            throw const BuildReadException(
              'This attempt can no longer be cancelled. Refresh the job with find_jobs.',
            );
          }
        }
      }
      throw BuildReadException('OpenCI could not complete $operation.');
    }
    return result['data'] as Map<String, dynamic>;
  }
}
