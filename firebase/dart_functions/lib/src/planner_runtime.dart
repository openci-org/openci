import 'package:googleapis_auth/auth_io.dart';
import 'package:http/http.dart' as http;

import 'create_build_jobs.dart';
import 'data_connect.dart';
import 'github_workflows.dart';
import 'planning_event.dart';

bool _isCloudGitHub(
  Map<String, String> environment,
  String githubApiBaseUrl,
  String githubBaseUrl,
) =>
    (environment['GCLOUD_PROJECT'] ?? environment['GOOGLE_CLOUD_PROJECT']) ==
        'openci-b1b91' &&
    githubApiBaseUrl == 'https://api.github.com' &&
    githubBaseUrl == 'https://github.com';

// Match the authenticated payload's numeric identities, independent of renames.
// Keep validation in sync with the Node CD and OAuth checks.
bool isRetiredRepository(
  PlanningEvent event, {
  required Map<String, String> environment,
  required String githubApiBaseUrl,
  required String githubBaseUrl,
}) {
  if (!_isCloudGitHub(environment, githubApiBaseUrl, githubBaseUrl)) {
    return false;
  }
  final all = environment['OPENCI_GENUINECI_CUTOVER'] == 'retired';
  const key = 'OPENCI_GENUINECI_RETIRED_REPOSITORIES';
  final configured = environment[key] ?? '';
  if (configured.isEmpty) return all;
  final owners = <String, String>{};
  for (final pair in configured.split(',')) {
    final ids = pair.split('/');
    if (all ||
        ids.length != 2 ||
        ids.any(
          (id) =>
              !RegExp(r'^[1-9][0-9]{0,15}$').hasMatch(id) ||
              int.parse(id) > 9007199254740991,
        ) ||
        owners.containsKey(ids.last)) {
      throw StateError('Invalid $key');
    }
    owners[ids.last] = ids.first;
  }
  return owners[event.repositoryId.toString()] == event.ownerId.toString();
}

// Only the Firebase planner filters migrated jobs. An empty set completes the
// task without loading sources. Null keeps normal discovery and trigger rules.
Set<String>? legacyWorkflowPaths(
  PlanningEvent event, {
  required Map<String, String> environment,
  required String githubApiBaseUrl,
  required String githubBaseUrl,
}) {
  if (!_isCloudGitHub(environment, githubApiBaseUrl, githubBaseUrl) ||
      event.repositoryId != 809190606 ||
      event.ownerId != 131457383 ||
      event.webhook.owner.toLowerCase() != 'openci-org' ||
      event.webhook.repo.toLowerCase() != 'openci') {
    return null;
  }
  return switch (environment['OPENCI_GENUINECI_CUTOVER']) {
    'ci' when event.webhook.triggerType == 'fork_pull_request' => const {},
    'ci' when !event.isRelease => const {
      'openci/apps/dashboard/web/hosting.dart',
      'openci/apps/website/website_cicd.dart',
    },
    'web' || 'all' when !event.isRelease => const {},
    'all' => const {'openci/firebase/functions_cd.dart'},
    _ => null,
  };
}

Uri dataConnectServiceUri(Map<String, String> environment) {
  final project =
      environment['GCLOUD_PROJECT'] ?? environment['GOOGLE_CLOUD_PROJECT'];
  if (project == null || !RegExp(r'^[a-z][a-z0-9-]+$').hasMatch(project)) {
    throw StateError('Missing Firebase project');
  }
  final serviceId =
      environment['OPENCI_DATA_CONNECT_SERVICE_ID'] ?? 'openci-b1b91-service';
  if (!RegExp(r'^[a-z][a-z0-9-]{0,62}$').hasMatch(serviceId)) {
    throw StateError('Invalid OPENCI_DATA_CONNECT_SERVICE_ID');
  }
  final host = environment['DATA_CONNECT_EMULATOR_HOST'];
  var origin = 'https://firebasedataconnect.googleapis.com';
  if (host != null) {
    if (environment['FUNCTIONS_EMULATOR'] != 'true' ||
        !project.startsWith('demo-') ||
        !RegExp(r'^(127\.0\.0\.1|localhost):\d+$').hasMatch(host)) {
      throw StateError('SQL Connect emulator must use a local demo project');
    }
    origin = 'http://$host';
  }
  return Uri.parse(
    '$origin/v1/projects/$project/locations/asia-northeast1/services/$serviceId',
  );
}

Future<String> runPlanner(
  String taskId, {
  required Map<String, String> environment,
  required String githubAppId,
  required String githubPrivateKey,
  required String githubApiBaseUrl,
  required String githubBaseUrl,
}) async {
  final serviceUri = dataConnectServiceUri(environment);
  final http.Client sqlClient = serviceUri.scheme == 'http'
      ? http.Client()
      : await clientViaApplicationDefaultCredentials(
          scopes: ['https://www.googleapis.com/auth/cloud-platform'],
        );
  final githubClient = http.Client();
  try {
    final workflows = GitHubWorkflows(
      client: githubClient,
      apiBaseUrl: githubApiBaseUrl,
      appJwt: () => GitHubWorkflows.signAppJwt(githubAppId, githubPrivateKey),
      allowLocalHttp: environment['FUNCTIONS_EMULATOR'] == 'true',
    );
    final planner = BuildJobPlanner(
      store: DataConnectPlanningStore(
        client: sqlClient,
        serviceUri: serviceUri,
        githubAppId: githubAppId,
        githubApiBaseUrl: githubApiBaseUrl,
        githubBaseUrl: githubBaseUrl,
      ),
      isRetired: (event) => isRetiredRepository(
        event,
        environment: environment,
        githubApiBaseUrl: githubApiBaseUrl,
        githubBaseUrl: githubBaseUrl,
      ),
      fetchWorkflows: (event) async {
        final paths = legacyWorkflowPaths(
          event,
          environment: environment,
          githubApiBaseUrl: githubApiBaseUrl,
          githubBaseUrl: githubBaseUrl,
        );
        if (paths == null) return workflows.fetch(event);
        if (paths.isEmpty) return const [];
        final files = await workflows.fetch(event);
        return files.where((file) => paths.contains(file.path)).toList();
      },
      fetchChangedFiles: workflows.fetchChangedFiles,
      observePullRequest: workflows.observePullRequest,
      resolveReleaseCommit: workflows.resolveReleaseCommit,
      resolveCheckRunIds: (event) =>
          workflows.resolveCheckRunIds(event, githubAppId),
    );
    return await planner.process(taskId);
  } finally {
    sqlClient.close();
    githubClient.close();
  }
}
