import 'package:openci_shared/openci_shared.dart';

import 'github_webhook_payload.dart';
import 'open_ci_parser.dart';

class SkippedWorkflow {
  const SkippedWorkflow(this.workflowName, this.workflowFileName);
  final String workflowName;
  final String workflowFileName;
}

class WorkflowPlan {
  const WorkflowPlan({
    this.jobs = const [],
    this.retryCheckRunIds = const [],
    this.skipped = const [],
    this.pathFilterReason,
    this.comparisonBaseSha,
    this.autoCancelWorkflowFiles = const {},
    this.cancelClosedPullRequest = false,
  });
  final List<BuildJobPlan> jobs;
  final List<String> retryCheckRunIds;
  final List<SkippedWorkflow> skipped;
  final String? pathFilterReason;
  final String? comparisonBaseSha;
  final Set<String> autoCancelWorkflowFiles;
  final bool cancelClosedPullRequest;
}

enum TriggerMatch { none, run, skipped, needsChangedFiles }

/// Both planners run a matching workflow if a complete diff is unavailable.
TriggerMatch matchWorkflow(
  ParsedWorkflow workflow, {
  required String eventType,
  required String branch,
  required List<String>? changedFiles,
}) {
  final triggers = workflow.ciTriggers
      .where((trigger) => trigger.matches(eventType: eventType, branch: branch))
      .toList();
  if (triggers.isEmpty) return TriggerMatch.none;
  if (triggers.any((trigger) => !trigger.hasPathFilter)) {
    return TriggerMatch.run;
  }
  if (changedFiles == null) return TriggerMatch.needsChangedFiles;
  return triggers.any((trigger) => trigger.matchesChangedFiles(changedFiles))
      ? TriggerMatch.run
      : TriggerMatch.skipped;
}

/// An unfiltered matching trigger already runs its workflow without an API call.
bool needsChangedFiles(
  Iterable<ParsedWorkflow> workflows,
  GitHubWebhookPayload event,
) => workflows.any(
  (workflow) =>
      matchWorkflow(
        workflow,
        eventType: event.triggerType,
        branch: event.triggerBranch,
        changedFiles: null,
      ) ==
      TriggerMatch.needsChangedFiles,
);

WorkflowPlan planJobs({
  required GitHubWebhookPayload event,
  required String teamId,
  required Iterable<ParsedWorkflow> workflows,
  ChangedFilesResult? changedFiles,
}) {
  final jobs = <BuildJobPlan>[];
  final skipped = <SkippedWorkflow>[];
  final autoCancelWorkflowFiles = <String>{};
  String? fallback;
  final complete =
      changedFiles?.isComplete == true &&
      changedFiles?.baseSha != null &&
      changedFiles?.headSha == event.commitSha;
  for (final workflow in workflows) {
    switch (matchWorkflow(
      workflow,
      eventType: event.triggerType,
      branch: event.triggerBranch,
      changedFiles: complete ? changedFiles!.paths : null,
    )) {
      case TriggerMatch.none:
        continue;
      case TriggerMatch.skipped:
        skipped.add(
          SkippedWorkflow(workflow.workflowName, workflow.workflowFileName),
        );
        continue;
      case TriggerMatch.needsChangedFiles:
        fallback = changedFiles?.reason ?? 'changed_files_unavailable';
      case TriggerMatch.run:
        break;
    }
    if (event.pullRequestNumber != null && workflow.cancelPreviousRuns) {
      autoCancelWorkflowFiles.add(workflow.workflowFileName);
    }
    jobs.add(
      BuildJobPlan(
        owner: event.owner,
        repo: event.repo,
        workflowName: workflow.workflowName,
        workflowFileName: workflow.workflowFileName,
        flutterVersion: workflow.flutterVersion,
        teamId: teamId,
        commitSha: event.commitSha,
        commitMessage: event.commitMessage,
        pullRequestNumber: event.pullRequestNumber,
        branch: event.branch,
        runsOn: workflow.machine.runsOn,
        installationId: event.installationId.toString(),
      ),
    );
  }
  return WorkflowPlan(
    jobs: jobs,
    skipped: skipped,
    pathFilterReason: fallback,
    comparisonBaseSha: changedFiles?.baseSha,
    autoCancelWorkflowFiles: autoCancelWorkflowFiles,
  );
}
