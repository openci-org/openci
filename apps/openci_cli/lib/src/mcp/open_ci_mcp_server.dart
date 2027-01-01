import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cli_util/cli_logging.dart';
import 'package:dart_mcp/server.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../auth/firebase_auth_client.dart';
import '../auth/supabase_api.dart';
import '../commands/sync/sync_workspace.dart';
import '../credential_store/credential_config.dart';
import '../secrets/secrets_api.dart';
import '../version.dart';
import 'build_api.dart';
import 'find_jobs.dart';
import 'job_logs.dart';
import 'local_secret_prompt.dart';

final class OpenCiMcpServer extends MCPServer with ToolsSupport {
  OpenCiMcpServer(
    super.channel,
    this._readProfile,
    this._client, {
    LocalSecretPrompt? secretPrompt,
  }) : _secretPrompt = secretPrompt ?? LocalSecretPrompt(),
       super.fromStreamChannel(
         implementation: Implementation(name: 'openci', version: openCIVersion),
       ) {
    registerTool(
      Tool(
        name: 'sync_workspace',
        description:
            'Generate OpenCI workspace paths and secret references in a local checkout. Defaults to both generators.',
        inputSchema: Schema.object(
          properties: {
            'directory': Schema.string(
              description:
                  'Absolute path to the workflow checkout or a subdirectory.',
              minLength: 1,
            ),
            'mode': Schema.string(pattern: r'^(all|paths|secrets)$'),
          },
          required: ['directory'],
          additionalProperties: false,
        ),
        annotations: ToolAnnotations(readOnlyHint: false, idempotentHint: true),
      ),
      _syncWorkspace,
    );
    registerTool(
      Tool(
        name: 'find_jobs',
        description:
            'Find OpenCI jobs for a GitHub PR URL (all its commits unless commit_sha is supplied), or for a repository and full commit SHA. Follow next_cursor with the same search for older matches, including after an empty page.',
        annotations: ToolAnnotations(readOnlyHint: true),
        inputSchema: Schema.object(
          properties: {
            'pr_url': Schema.string(maxLength: 2048),
            'repository': Schema.string(
              description:
                  'owner/repo for github.com or an HTTPS repository URL for GitHub Enterprise.',
              maxLength: 2048,
            ),
            'commit_sha': Schema.string(
              pattern: r'^(?:[a-fA-F0-9]{40}|[a-fA-F0-9]{64})$',
            ),
            'cursor': Schema.string(pattern: r'^(jobs|team):[0-9]{1,9}$'),
          },
          additionalProperties: false,
        ),
      ),
      (request) => _call(request, findJobs),
    );
    registerTool(
      Tool(
        name: 'get_job_logs',
        description:
            'Read a bounded excerpt of saved OpenCI build output. Omit run_id for the current attempt. Pass a stored run_id for an earlier attempt or with a log cursor.',
        annotations: ToolAnnotations(readOnlyHint: true),
        inputSchema: Schema.object(
          properties: {
            'job_id': Schema.string(minLength: 1, maxLength: 512),
            'run_id': Schema.string(minLength: 1, maxLength: 512),
            'cursor': Schema.string(pattern: r'^[1-9][0-9]{0,17}:[0-9]{1,5}$'),
          },
          required: ['job_id'],
          additionalProperties: false,
        ),
      ),
      (request) => _call(request, getJobLogs),
    );
    for (final retry in [false, true]) {
      registerTool(
        Tool(
          name: retry ? 'retry_job' : 'cancel_job',
          description: retry
              ? 'Retry one completed job in the active team. Supabase creates a new job ID on each request. Check find_jobs before retrying a timed-out request.'
              : 'Cancel one QUEUED or IN_PROGRESS job in the active OpenCI team.',
          annotations: ToolAnnotations(
            readOnlyHint: false,
            destructiveHint: true,
            idempotentHint: !retry,
          ),
          inputSchema: Schema.object(
            properties: {
              'job_id': Schema.string(
                pattern: r'^[!-~]+$',
                minLength: 1,
                maxLength: 255,
              ),
              'expected_retry_count': Schema.int(
                description:
                    'Pass the retry_count from find_jobs. Keep it when repeating this request.',
                minimum: 0,
                maximum: 2147483647,
              ),
            },
            required: ['job_id', 'expected_retry_count'],
            additionalProperties: false,
          ),
        ),
        (request) => _call(request, (api, args) {
          final jobId = args['job_id'] as String;
          final count = args['expected_retry_count'] as int;
          return retry
              ? api.retryInTeam(jobId, count)
              : api.cancelBuildJob(jobId: jobId, expectedRetryCount: count);
        }),
      );
    }
    registerTool(
      Tool(
        name: 'register_secret',
        description:
            'Create or update a secret for the active OpenCI team. '
            'Pass only its name. The user enters the value in a masked local browser form.',
        annotations: ToolAnnotations(
          readOnlyHint: false,
          destructiveHint: true,
        ),
        inputSchema: _secretSchema,
      ),
      _registerSecret,
      // The SDK's validation messages can echo invalid input into the chat.
      validateArguments: false,
    );
  }

  static const _loginRequired =
      'Run openci login in your terminal and select a team.';
  static final _secretSchema = Schema.object(
    properties: {
      'name': Schema.string(
        pattern: r'^[A-Za-z_][A-Za-z0-9_]*$',
        maxLength: 255,
      ),
    },
    required: ['name'],
    additionalProperties: false,
  );

  final Future<AuthProfile?> Function() _readProfile;
  final http.Client _client;
  final LocalSecretPrompt _secretPrompt;
  Future<AuthProfile?>? _pendingProfile;

  Future<AuthProfile?> _activeProfile() async {
    // Concurrent calls share one refresh; the next call sees any team switch.
    final profile = await (_pendingProfile ??= _readProfile().whenComplete(
      () => _pendingProfile = null,
    ));
    if (profile == null ||
        !profile.hasUserSession ||
        profile.token.isEmpty ||
        profile.teamId.isEmpty) {
      return null;
    }
    return profile;
  }

  Future<CallToolResult> _call(
    CallToolRequest request,
    Future<Map<String, Object?>> Function(BuildApi, Map<String, Object?>)
    operation,
  ) async {
    try {
      final profile = await _activeProfile();
      if (profile == null) return _error(_loginRequired);
      final result = await operation(
        BuildApi(profile, _client),
        request.arguments ?? {},
      );
      return _result(result);
    } on BuildReadException catch (e) {
      return _error(e.message);
    } on FirebaseAuthException {
      return _error('Sign in again with openci login.');
    } on SupabaseRequestException catch (error) {
      return _error(
        error.status == 401
            ? _loginRequired
            : 'The Supabase request failed (HTTP ${error.status}). Check the job with find_jobs.',
      );
    } on TimeoutException {
      return _error(
        'The OpenCI request timed out. Check the job with find_jobs.',
      );
    } catch (_) {
      return _error(
        'Could not complete the OpenCI request. Check your connection and openci status.',
      );
    }
  }

  Future<CallToolResult> _syncWorkspace(CallToolRequest request) async {
    final args = request.arguments!;
    final directory = Directory(args['directory'] as String);
    if (!p.isAbsolute(directory.path) || !await directory.exists()) {
      return _error('Pass an existing absolute directory path.');
    }
    final mode = args['mode'] ?? 'all';
    final logger = _SyncLogger();
    final code = await SyncWorkspace(
      logger: logger,
      workingDirectory: directory,
    ).run(paths: mode != 'secrets', secrets: mode != 'paths');
    return CallToolResult(
      isError: code != 0,
      content: [TextContent(text: logger.messages.join('\n'))],
    );
  }

  Future<CallToolResult> _registerSecret(CallToolRequest request) async {
    try {
      final args = request.arguments ?? {};
      if (_secretSchema.validate(args).isNotEmpty) {
        return _error(
          'Pass only a valid secret name. Enter the value in the local form.',
        );
      }
      final name = args['name'] as String;
      final profile = await _activeProfile();
      if (profile == null) return _error(_loginRequired);
      final endpoint = secretFunctionEndpoint(profile);
      if (!isActive) return _result({'status': 'cancelled'});
      final value = await _secretPrompt.read(name, profile.teamId);
      if (value == null || !isActive) return _result({'status': 'cancelled'});

      final current = await _activeProfile();
      if (current == null ||
          current.teamId != profile.teamId ||
          secretFunctionEndpoint(current) != endpoint) {
        return _error(
          'The active OpenCI team or server changed. Start registration again.',
        );
      }
      if (!isActive) return _result({'status': 'cancelled'});
      final response = await SecretsApi(
        current,
        client: _client,
      ).saveSecret(current.teamId, {'name': name, 'value': value});
      if (!response.isSuccessful) {
        return _error(
          'OpenCI could not save the secret (HTTP ${response.statusCode}).',
        );
      }
      if (response.body?['success'] != true) {
        return _error('OpenCI did not confirm the secret was saved.');
      }
      return _result({
        'status': 'saved',
        'name': name,
        'team_id': current.teamId,
      });
    } on SecretPromptException catch (e) {
      return _error(e.message);
    } on FirebaseAuthException {
      return _error(_loginRequired);
    } catch (_) {
      // Connection errors and malformed responses can contain submitted values.
      return _error(
        'Could not confirm the save. Check the active team with openci status.',
      );
    }
  }

  @override
  Future<void> shutdown() {
    _secretPrompt.cancel();
    return super.shutdown();
  }

  CallToolResult _result(Map<String, Object?> result) =>
      CallToolResult(content: [TextContent(text: jsonEncode(result))]);

  CallToolResult _error(String message) =>
      CallToolResult(isError: true, content: [TextContent(text: message)]);
}

// MCP reserves stdout for protocol frames. Include CLI diagnostics in the reply.
final class _SyncLogger extends StandardLogger {
  final messages = <String>[];

  @override
  void stdout(String message) => messages.add(message);

  @override
  void stderr(String message) => messages.add(message);
}
