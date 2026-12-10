import 'package:dashboard/app_strings.dart';
import 'package:dashboard/build_logs/build_jobs_provider.dart';
import 'package:dashboard/cicd_log/detail/build_step_providers.dart';
import 'package:dashboard/cicd_log/detail/job_status_icon.dart';
import 'package:dashboard/cicd_log/detail/patrol_recordings.dart';
import 'package:dashboard/cicd_log/detail/retry_job_button.dart';
import 'package:dashboard/extensions/circular_progress_indicator_extensions.dart';
import 'package:dashboard/responsive/desktop_max_width.dart';
import 'package:dashboard/utilities/async_error_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

void _closeLogDetail(BuildContext context) {
  if (context.canPop()) {
    context.pop();
  } else {
    context.go('/');
  }
}

class CicdLogDetailRoutePage extends ConsumerWidget {
  const CicdLogDetailRoutePage({
    super.key,
    required this.buildJobId,
  });

  final String buildJobId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final buildJobAsync = ref.watch(buildJobByIdProvider(buildJobId));
    return buildJobAsync.when(
      loading: () => CircularProgressIndicator.adaptive().withScaffoldCenter(),
      error: (err, _) => Scaffold(
        body: Center(child: Text(context.t.common.error(error: err))),
      ),
      data: (buildJob) {
        if (buildJob == null) {
          return Scaffold(
            appBar: AppBar(
              leading: IconButton(
                icon: const Icon(Icons.close_rounded),
                onPressed: () => _closeLogDetail(context),
              ),
            ),
            body: Center(
              child: Text(context.t.logs.jobNotFound),
            ),
          );
        }

        return CicdLogDetailPage(buildJob: buildJob);
      },
    );
  }
}

class CicdLogDetailPage extends ConsumerWidget {
  const CicdLogDetailPage({
    super.key,
    required this.buildJob,
  });

  final BuildJob buildJob;

  String get buildJobId => buildJob.id;
  String get runId => buildJob.latestRunId ?? '';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = buildJob.status == BuildJobStatus.FAILURE
        ? buildJob.failureSummary?.trim()
        : null;
    final hasSummary = summary != null && summary.isNotEmpty;
    final stepsAsync = ref.watch(
      buildStepSummariesProvider(
        buildJobId: buildJobId,
        runId: runId,
      ),
    );

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        title: Text(context.t.logs.detailTitle),
        leading: IconButton(
          icon: const Icon(Icons.close_rounded),
          onPressed: () => _closeLogDetail(context),
        ),
        actions: [
          RetryJobButton(job: buildJob),
          IconButton(
            icon: const Icon(Icons.copy_all_rounded),
            tooltip: context.t.logs.copyAll,
            onPressed: () async {
              try {
                final allLogs = await ref.read(
                  allBuildStepLogsProvider(
                    buildJobId: buildJobId,
                    runId: runId,
                  ).future,
                );
                final text = [
                  if (hasSummary) summary,
                  if (allLogs.isNotEmpty) allLogs,
                ].join('\n\n');
                if (text.isEmpty) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(context.t.logs.nothingToCopy),
                        duration: Duration(seconds: 2),
                      ),
                    );
                  }
                  return;
                }
                await Clipboard.setData(ClipboardData(text: text));
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(context.t.logs.copiedAll),
                      duration: Duration(seconds: 2),
                    ),
                  );
                }
              } catch (e) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(context.t.logs.copyFailed(error: e)),
                      duration: const Duration(seconds: 2),
                    ),
                  );
                }
              }
            },
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: desktopMaxWidth),
          child: SafeArea(
            top: false,
            child: CustomScrollView(
              slivers: [
                if (buildJob.retryCount > 0 &&
                    buildJob.status == BuildJobStatus.QUEUED)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        runId.isEmpty
                            ? context.t.logs.retryWaiting
                            : context.t.logs.retryWaitingPreviousLogs,
                      ),
                    ),
                  ),
                if (hasSummary)
                  SliverToBoxAdapter(child: _FailureSummary(summary: summary)),
                if (buildJob.teamId case final teamId?)
                  SliverToBoxAdapter(
                    child: PatrolRecordings(teamId: teamId, jobId: buildJobId),
                  ),
                stepsAsync.when(
                  data: (steps) {
                    if (steps.isEmpty) {
                      return SliverFillRemaining(
                        hasScrollBody: false,
                        child: hasSummary
                            ? const SizedBox.shrink()
                            : Center(child: Text(context.t.logs.noSteps)),
                      );
                    }
                    return SliverPadding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      sliver: SliverList.builder(
                        itemCount: steps.length,
                        itemBuilder: (context, index) => _StepAccordion(
                          step: steps[index],
                          buildJobId: buildJobId,
                        ),
                      ),
                    );
                  },
                  loading: () => SliverFillRemaining(
                    hasScrollBody: false,
                    child: CircularProgressIndicator.adaptive().withCenter(),
                  ),
                  error: (error, stack) => SliverFillRemaining(
                    hasScrollBody: false,
                    child: asyncErrorWidget(error, stack),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FailureSummary extends StatelessWidget {
  const _FailureSummary({required this.summary});

  final String summary;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.all(16),
      color: colors.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              context.t.logs.failureReason,
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: colors.onErrorContainer,
              ),
            ),
            const SizedBox(height: 8),
            SelectableText(
              summary,
              style: TextStyle(color: colors.onErrorContainer),
            ),
          ],
        ),
      ),
    );
  }
}

class _StepAccordion extends HookConsumerWidget {
  const _StepAccordion({
    required this.step,
    required this.buildJobId,
  });

  final BuildStep step;
  final String buildJobId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isExpanded = useState(false);
    final theme = Theme.of(context);

    final durationText = step.durationMs == 0
        ? ''
        : '${(step.durationMs / 1000).round()}s';

    return Container(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: theme.dividerColor.withValues(alpha: 0.5),
            width: 0.5,
          ),
        ),
      ),
      child: Theme(
        data: theme.copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          leading: jobStatusIcon(step, theme),
          title: Text(
            step.name,
            style: const TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: 14,
            ),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (durationText.isNotEmpty)
                Text(
                  durationText,
                  style: TextStyle(
                    color: theme.colorScheme.outline,
                    fontSize: 12,
                  ),
                ),
              const SizedBox(width: 8),
              Icon(
                isExpanded.value
                    ? Icons.keyboard_arrow_up_rounded
                    : Icons.keyboard_arrow_down_rounded,
                color: theme.colorScheme.outline,
              ),
            ],
          ),
          onExpansionChanged: (expanded) {
            isExpanded.value = expanded;
          },
          children: [
            if (isExpanded.value)
              _StepLogsContent(
                buildJobId: buildJobId,
                runId: step.runId,
                stepId: step.id,
              ),
          ],
        ),
      ),
    );
  }
}

class _StepLogsContent extends ConsumerWidget {
  const _StepLogsContent({
    required this.buildJobId,
    required this.runId,
    required this.stepId,
  });

  final String buildJobId;
  final String runId;
  final String stepId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final detailAsync = ref.watch(
      buildStepLogDetailProvider(
        buildJobId: buildJobId,
        runId: runId,
        stepId: stepId,
      ),
    );

    final logs = detailAsync.value ?? [];
    if (detailAsync.hasError) {
      return asyncErrorWidget(detailAsync.error!, detailAsync.stackTrace!);
    }
    if (detailAsync.isLoading && !detailAsync.hasValue) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Center(child: CircularProgressIndicator.adaptive()),
      );
    }

    if (logs.isEmpty) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: 12.0, horizontal: 16.0),
        child: Text(
          context.t.logs.unavailable,
          style: TextStyle(color: Colors.grey, fontSize: 13),
        ),
      );
    }

    return Stack(
      children: [
        Container(
          color: Colors.black,
          padding: const EdgeInsets.only(
            top: 40,
            bottom: 8,
            left: 16,
            right: 16,
          ),
          width: double.infinity,
          child: SelectionArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: logs.map((log) {
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(
                    log.endsWith('\n') ? log.substring(0, log.length - 1) : log,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ),
        Positioned(
          top: 4,
          right: 4,
          child: IconButton(
            icon: const Icon(
              Icons.copy_rounded,
              color: Colors.white60,
              size: 18,
            ),
            tooltip: context.t.logs.copy,
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: logs.join()));
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(context.t.logs.copied),
                    duration: Duration(seconds: 2),
                  ),
                );
              }
            },
          ),
        ),
      ],
    );
  }
}
