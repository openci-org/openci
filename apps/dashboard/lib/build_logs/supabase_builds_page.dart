import 'dart:async';

import 'package:dashboard/app_strings.dart';
import 'package:dashboard/build_logs/chips/job_status.dart';
import 'package:dashboard/build_logs/supabase_builds.dart';
import 'package:dashboard/github/github_layout.dart';
import 'package:dashboard/team/supabase_team_card.dart';
import 'package:dashboard/utilities/snack_bar_extension.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

part 'run_history.dart';
part 'run_output.dart';

class SupabaseBuildLink extends HookWidget {
  const SupabaseBuildLink({
    super.key,
    required this.client,
    required this.jobId,
  });
  final SupabaseClient client;
  final String jobId;

  @override
  Widget build(BuildContext context) {
    final revision = useState(0);
    final team = useFuture(
      useMemoized(() => SupabaseBuilds.forJob(client, jobId), [
        client,
        jobId,
        revision.value,
      ]),
      preserveState: false,
    );
    if (team.data case final api?) {
      return SupabaseBuildDetailPage(api: api, jobId: jobId);
    }
    return Scaffold(
      appBar: AppBar(title: Text(context.t.logs.detailTitle)),
      body: team.connectionState == ConnectionState.done && !team.hasError
          ? Center(child: Text(context.t.logs.jobNotFound))
          : _Waiting(error: team.hasError, retry: () => revision.value++),
    );
  }
}

class SupabaseBuildsPage extends HookWidget {
  const SupabaseBuildsPage({
    super.key,
    required this.api,
    required this.teamName,
    this.onUsage,
    this.embedded = false,
  });
  final SupabaseBuilds api;
  final String teamName;
  final VoidCallback? onUsage;
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final revision = useState(0);
    final jobs = useStream(
      useMemoized(api.recent, [api, revision.value]),
      preserveState: false,
    );
    void refresh() => revision.value++;

    Future<void> open(String id) async {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => SupabaseBuildDetailPage(api: api, jobId: id),
        ),
      );
      if (context.mounted) refresh();
    }

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !embedded,
        titleSpacing: embedded ? 20 : null,
        title: Text(t.logs.history),
        actionsPadding: const EdgeInsets.only(right: 8),
        actions: [
          if (onUsage != null)
            TextButton(onPressed: onUsage, child: Text(t.logs.usage)),
          IconButton(
            onPressed: refresh,
            tooltip: t.common.reload,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _Body(
        child: switch (jobs.data) {
          [] => Center(child: Text(t.logs.emptyBuilds)),
          final list? => _RunHistory(
            jobs: list,
            teamName: teamName,
            open: open,
          ),
          null => _Waiting(error: jobs.hasError, retry: refresh),
        },
      ),
    );
  }
}

String _ref(BuildJob job, {bool includeCommit = true}) => [
  ?job.repository,
  if (includeCommit && job.pullRequest != null) '#${job.pullRequest}',
  ?job.branch,
  if (includeCommit) ?_shortSha(job),
].join(' · ');

String? _duration(Translations t, DateTime? start, DateTime? end) {
  if (start == null || end == null || end.isBefore(start)) return null;
  final seconds = end.difference(start).inSeconds;
  return seconds >= 60
      ? t.logs.durationMinutesSeconds(
          minutes: seconds ~/ 60,
          seconds: seconds % 60,
        )
      : t.logs.durationSeconds(seconds: seconds);
}

String? _shortSha(BuildJob job) {
  final sha = job.sha;
  return sha != null && sha.length > 7 ? sha.substring(0, 7) : sha;
}

class SupabaseBuildDetailPage extends HookWidget {
  const SupabaseBuildDetailPage({
    super.key,
    required this.api,
    required this.jobId,
    this.initialStepId,
  });
  final SupabaseBuilds api;
  final String jobId;
  final String? initialStepId;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final id = useState(jobId);
    final busy = useState(false);
    final revision = useState(0);
    final detail = useStream(
      useMemoized(() => api.detail(id.value), [api, id.value, revision.value]),
      preserveState: false,
    );
    void refresh() => revision.value++;
    Future<void> act(BuildJob job) async {
      if (busy.value) return;
      busy.value = true;
      try {
        if (job.active) {
          await api.cancel(job.id);
          if (context.mounted) refresh();
        } else {
          final retry = await api.retry(job.id);
          if (context.mounted) id.value = retry;
        }
      } catch (_) {
        if (context.mounted) {
          context.showSnackBarMessage(
            job.active ? t.common.operationFailed : t.logs.retryFailed,
          );
        }
      } finally {
        if (context.mounted) busy.value = false;
      }
    }

    final colors = Theme.of(context).colorScheme;
    final current = detail.data;
    final filter = useState<String?>(null);
    return Scaffold(
      backgroundColor: colors.surfaceContainerLowest,
      appBar: _logBar(
        context,
        label: t.logs.detailTitle,
        number: current?.job.runNumber,
        filter: filter,
        actions: [
          IconButton(
            onPressed: refresh,
            tooltip: t.common.reload,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _Body(
        child: current == null
            ? _Waiting(error: detail.hasError, retry: refresh)
            : _RunLog(
                key: ValueKey(current.job.id),
                api: api,
                detail: current,
                query: filter.value,
                initialStepId: current.job.id == jobId ? initialStepId : null,
                busy: busy.value,
                onAction: () => act(current.job),
              ),
      ),
    );
  }
}

class _Title extends StatelessWidget {
  const _Title({required this.label, this.number});
  final String label;
  final int? number;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text.rich(
      TextSpan(
        text: label,
        children: [
          if (number != null)
            TextSpan(
              text: '  #$number',
              style: theme.textTheme.bodyLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}

class _RunLog extends HookWidget {
  const _RunLog({
    super.key,
    required this.api,
    required this.detail,
    required this.query,
    required this.initialStepId,
    required this.busy,
    required this.onAction,
  });
  final SupabaseBuilds api;
  final BuildDetail detail;
  final String? query;
  final String? initialStepId;
  final bool busy;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final (job: job, steps: steps) = detail;
    final status = ChipStatus.from(job.status);
    final duration = _duration(
      t,
      job.created,
      job.finished ?? (job.active ? DateTime.now() : null),
    );
    final canAct =
        job.active || (job.repository != null && job.status != 'skipped');
    final ref = [?job.branch, ?_shortSha(job)].join(' ');
    final repository = [
      ?job.repository,
      if (job.pullRequest != null) '#${job.pullRequest}',
    ].join(' · ');
    final selected = steps
        .where((step) => step.id == initialStepId)
        .firstOrNull;
    final focused = selected ?? steps.lastOrNull;
    // Until a user changes the selection, follow the newest step as it starts.
    final manual = useState<Set<String>?>(null);
    final expanded = manual.value ?? {?focused?.id};
    final all = steps.every((step) => expanded.contains(step.id));
    return ListView(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              Icon(status.icon, size: 20, color: status.color(colors)),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  [status.label(t), ?duration].join('  '),
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: status.color(colors),
                  ),
                ),
              ),
              if (ref.isNotEmpty)
                Expanded(
                  flex: 2,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Icon(
                        Icons.account_tree_outlined,
                        size: 17,
                        color: colors.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          ref,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontFamily: 'Roboto Mono',
                            fontFamilyFallback: const [
                              'monospace',
                              'Noto Sans JP',
                            ],
                            fontSize: 13,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      job.name,
                      style: theme.textTheme.titleMedium,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (repository.isNotEmpty)
                      Text(repository, style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
              if (canAct)
                Flexible(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: busy || (job.active && job.cancelling)
                          ? null
                          : onAction,
                      icon: Icon(
                        job.active ? Icons.stop_circle_outlined : Icons.replay,
                      ),
                      label: Text(
                        job.active
                            ? job.cancelling
                                  ? t.logs.cancelling
                                  : t.logs.cancelBuild
                            : t.logs.retryJob,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (job.status == 'succeeded' && job.pullRequest != null)
          _Preview(key: ValueKey(job.id), api: api, jobId: job.id),
        if (steps.isEmpty && !job.active)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(t.logs.noSteps),
          ),
        if (steps.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 16, right: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    t.logs.stepCount(count: steps.length),
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => manual.value = all
                      ? {}
                      : {for (final step in steps) step.id},
                  child: Text(all ? t.logs.collapseAll : t.logs.expandAll),
                ),
              ],
            ),
          ),
        for (final step in [
          ?selected,
          ...steps.reversed.where((step) => step != selected),
        ])
          _StepTile(
            key: ValueKey(step.id),
            api: api,
            step: step,
            number: job.runNumber,
            query: query,
            expanded: expanded.contains(step.id),
            onToggle: () {
              final next = {...expanded};
              if (!next.remove(step.id)) next.add(step.id);
              manual.value = next;
            },
          ),
      ],
    );
  }
}

class _StepTile extends StatelessWidget {
  const _StepTile({
    super.key,
    required this.api,
    required this.step,
    required this.number,
    required this.expanded,
    required this.query,
    required this.onToggle,
  });
  final SupabaseBuilds api;
  final BuildStep step;
  final int? number;
  final bool expanded;
  final String? query;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final theme = Theme.of(context);
    final status = ChipStatus.from(step.status);
    final duration = _duration(
      t,
      step.started,
      step.finished ?? (step.status == 'running' ? DateTime.now() : null),
    );
    return Column(
      children: [
        Semantics(
          expanded: expanded,
          child: ListTile(
            minTileHeight: 64,
            contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            horizontalTitleGap: 12,
            minLeadingWidth: 24,
            leading: Icon(
              status.icon,
              color: status.color(theme.colorScheme),
              size: 22,
            ),
            title: Text(
              t.logs.step(number: step.position),
              style: theme.textTheme.titleMedium,
            ),
            subtitle: Text(
              [
                status.label(t),
                if (step.exitCode case final code?) t.logs.exitCode(code: code),
                ?duration,
              ].join(' · '),
              style: theme.textTheme.bodySmall,
            ),
            trailing: Icon(expanded ? Icons.expand_less : Icons.expand_more),
            onTap: onToggle,
          ),
        ),
        if (expanded) _Logs(api: api, step: step, number: number, query: query),
        const Divider(indent: 16, endIndent: 16, height: 1),
      ],
    );
  }
}

// Preview metadata is optional. A missing RPC on older installations must
// never prevent a member from reading the logs.
class _Preview extends HookWidget {
  const _Preview({super.key, required this.api, required this.jobId});
  final SupabaseBuilds api;
  final String jobId;

  @override
  Widget build(BuildContext context) {
    final preview = useFuture(
      useMemoized(() => api.preview(jobId), [api, jobId]),
      preserveState: false,
    ).data;
    final expired = useState(false);
    useEffect(() {
      if (preview == null) return null;
      final timer = Timer(
        preview.expiresAt.difference(DateTime.now()),
        () => expired.value = true,
      );
      return timer.cancel;
    }, [preview]);
    if (preview == null || expired.value) return const SizedBox.shrink();
    final local = MaterialLocalizations.of(context);
    final date = local.formatShortDate(preview.expiresAt);
    final time = local.formatTimeOfDay(
      TimeOfDay.fromDateTime(preview.expiresAt),
    );
    return ListTile(
      leading: const Icon(Icons.open_in_new),
      title: Text(context.t.logs.openPreview),
      subtitle: Text(context.t.logs.previewExpiresAt(date: '$date $time')),
      onTap: () async {
        if (!preview.expiresAt.isAfter(DateTime.now())) {
          expired.value = true;
          return;
        }
        try {
          final opened = await launchUrl(
            preview.url,
            mode: LaunchMode.externalApplication,
            webOnlyWindowName: '_blank',
          );
          if (opened) return;
        } catch (_) {
          // The platform could not launch a browser.
        }
        if (context.mounted) {
          context.showSnackBarMessage(context.t.common.operationFailed);
        }
      },
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 960),
        child: child,
      ),
    ),
  );
}

class _Waiting extends StatelessWidget {
  const _Waiting({required this.error, required this.retry});
  final bool error;
  final VoidCallback retry;

  @override
  Widget build(BuildContext context) => Center(
    child: error
        ? Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(context.t.common.operationFailed),
              TextButton(onPressed: retry, child: Text(context.t.common.retry)),
            ],
          )
        : const CircularProgressIndicator.adaptive(),
  );
}
