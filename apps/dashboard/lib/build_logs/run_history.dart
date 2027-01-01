part of 'supabase_builds_page.dart';

class _RunHistory extends StatelessWidget {
  const _RunHistory({
    required this.jobs,
    required this.teamName,
    required this.open,
  });

  final List<BuildJob> jobs;
  final String teamName;
  final ValueChanged<String> open;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final text = Theme.of(context).textTheme;
    final first = jobs.first;
    final sameRef =
        first.repository != null &&
        jobs.every(
          (job) =>
              job.repository == first.repository && job.branch == first.branch,
        );
    // Keep every active run and the latest result above the earlier runs.
    final active = jobs.where((job) => job.active).toList();
    final ordered = [...active, ...jobs.where((job) => !job.active)];
    final earlier = active.length + 1;
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(20, 52, 20, 24),
      itemCount: ordered.length,
      itemBuilder: (context, index) {
        final job = ordered[index];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (index == 0) ...[
              SupabaseTeamCard(
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                  minTileHeight: 56,
                  horizontalTitleGap: 12,
                  minLeadingWidth: 24,
                  leading: sameRef
                      ? githubLogo()
                      : const Icon(Icons.groups_outlined),
                  title: Tooltip(
                    message: teamName,
                    child: Text(
                      sameRef
                          ? _ref(first, includeCommit: jobs.length == 1)
                          : teamName,
                      style: text.labelLarge,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(t.logs.recent, style: text.titleMedium),
            ],
            if (index == earlier) ...[
              const SizedBox(height: 30),
              Text(t.logs.earlier, style: text.titleMedium),
            ],
            const SizedBox(height: 12),
            _RunCard(
              job: job,
              recent: index < earlier,
              sameRef: sameRef,
              onTap: () => open(job.id),
            ),
          ],
        );
      },
    );
  }
}

class _RunCard extends StatelessWidget {
  const _RunCard({
    required this.job,
    required this.recent,
    required this.sameRef,
    required this.onTap,
  });
  final BuildJob job;
  final bool recent;
  final bool sameRef;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final status = ChipStatus.from(job.status);
    final local = MaterialLocalizations.of(context);
    final highlighted =
        recent && (job.active || status.failed || status == ChipStatus.success);
    final circle = highlighted && !job.active;
    final (background, foreground) = !highlighted
        ? (colors.surfaceContainerLowest, colors.onSurface)
        : status.failed
        ? (colors.tertiaryContainer, colors.onTertiaryContainer)
        : (colors.primaryContainer, colors.onPrimaryContainer);
    final label = status.label(context.t);
    final date = local.formatShortDate(job.created);
    final time = local.formatTimeOfDay(TimeOfDay.fromDateTime(job.created));
    final duration = _duration(
      context.t,
      job.created,
      job.finished ?? (job.active ? DateTime.now() : null),
    );
    final ref = sameRef
        ? [
            if (job.pullRequest != null) '#${job.pullRequest}',
            ?_shortSha(job),
          ].join(' · ')
        : _ref(job);
    return Material(
      color: background,
      borderRadius: BorderRadius.circular(circle ? 20 : 16),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
        horizontalTitleGap: recent ? 12 : 16,
        minLeadingWidth: 24,
        minTileHeight: circle
            ? 80
            : job.active
            ? 76
            : 72,
        onTap: onTap,
        leading: circle
            ? CircleAvatar(
                radius: 20,
                backgroundColor: status.failed
                    ? colors.surfaceContainerLowest
                    : colors.primary,
                foregroundColor: status.failed ? foreground : colors.onPrimary,
                child: Icon(status.icon, size: 22),
              )
            : Icon(
                status.icon,
                color: status.failed ? colors.error : colors.primary,
              ),
        title: Text(
          job.runNumber == null ? job.name : '#${job.runNumber}  ${job.name}',
          style: theme.textTheme.titleMedium?.copyWith(color: foreground),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Tooltip(
          message: '$date $time',
          child: Text(
            [
              label,
              if (ref.isNotEmpty) ref,
              duration ?? '$date $time',
            ].join(' · '),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: highlighted ? foreground : colors.onSurfaceVariant,
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        trailing: circle ? null : const Icon(Icons.chevron_right),
      ),
    );
  }
}
