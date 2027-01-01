import 'package:dashboard/app_strings.dart';
import 'package:dashboard/build_logs/chips/job_status.dart';
import 'package:dashboard/build_logs/supabase_builds.dart';
import 'package:dashboard/build_logs/supabase_builds_page.dart';
import 'package:dashboard/dashboard/flow_drafts.dart';
import 'package:dashboard/dashboard/flow_editor.dart';
import 'package:dashboard/dashboard/flow_proposal.dart';
import 'package:dashboard/dashboard/flow_settings.dart';
import 'package:dashboard/dashboard/flow_spec.dart';
import 'package:dashboard/github/github_app_api.dart';
import 'package:dashboard/github/github_layout.dart';
import 'package:dashboard/team/supabase_teams.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Draft configurations and recorded runs have separate sources of truth.
class DashboardFlows extends HookWidget {
  const DashboardFlows({
    super.key,
    required this.api,
    required this.team,
    required this.client,
    required this.onRuns,
    required this.onConnections,
  });

  final SupabaseBuilds api;
  final SupabaseTeam team;
  final SupabaseClient client;
  final VoidCallback onRuns;
  final VoidCallback onConnections;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final theme = Theme.of(context);
    final revision = useState(0);
    final selection = useState<(String?, String)?>(null);
    final jobs = useStream(
      useMemoized(api.recent, [api, revision.value]),
      preserveState: false,
    );
    // The API returns newest first. Re-runs of the same workflow should
    // update its flow without moving a user's explicit selection.
    final flows = <(String?, String), BuildJob>{};
    for (final job in jobs.data ?? const <BuildJob>[]) {
      flows.putIfAbsent((job.repository, job.name), () => job);
    }
    final selected = flows[selection.value] ?? flows.values.firstOrNull;
    final drafts = useMemoized(() => FlowDrafts(client, team.id), [
      client,
      team.id,
    ]);
    final saved = useFuture(
      useMemoized(drafts.list, [drafts, revision.value]),
      preserveState: false,
    );
    final repos = useFuture(
      useMemoized(() => GitHubAppApi(client, team.id).connected(), [
        client,
        team.id,
        revision.value,
      ]),
      preserveState: false,
    );
    final connected = repos.data ?? const <GitHubRepository>[];
    final active = connected.where((repo) => !repo.needsAuthorization);
    final seen = <int>{};
    final ambiguous = <int>{
      for (final repo in active)
        if (!seen.add(repo.repositoryId)) repo.repositoryId,
    };
    final available = {
      for (final repo in active)
        if (!ambiguous.contains(repo.repositoryId)) repo.repositoryId: repo,
    };
    final s = t.flowEditor;
    final config = saved.data ?? const <FlowDraft>[];

    Future<void> edit(GitHubRepository repo, [FlowDraft? draft]) async {
      final settings = draft == null
          ? await editFlowSettings(
              context,
              repo,
              _suggest(repo, config),
              creating: true,
            )
          : (spec: draft.spec, path: draft.path);
      if (!context.mounted || settings == null) return;
      await Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => FlowEditor(
            repository: repo,
            api: drafts,
            ai: FlowAi(client, team.id, repo.repositoryId),
            initial: settings,
            draft: draft,
          ),
        ),
      );
      if (context.mounted) revision.value++;
    }

    Future<void> create() async {
      final chosen =
          available.values.singleOrNull ??
          await showModalBottomSheet<GitHubRepository>(
            context: context,
            showDragHandle: true,
            useSafeArea: true,
            builder: (sheet) => SafeArea(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                children: [
                  Text(s.selectRepo, style: theme.textTheme.titleLarge),
                  for (final repo in available.values)
                    ListTile(
                      leading: githubLogo(),
                      title: Text(repo.name),
                      subtitle: Text(repo.branch),
                      onTap: () => Navigator.pop(sheet, repo),
                    ),
                ],
              ),
            ),
          );
      if (context.mounted && chosen != null) await edit(chosen);
    }

    return Scaffold(
      backgroundColor: theme.colorScheme.surfaceContainerLow,
      appBar: AppBar(
        titleSpacing: 20,
        title: Text(selected?.name ?? t.settings.flows),
        actions: [
          IconButton(
            tooltip: t.common.reload,
            icon: const Icon(Icons.refresh),
            onPressed: () => revision.value++,
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton.icon(
              onPressed: onRuns,
              icon: const Icon(Icons.history, size: 18),
              label: Text(t.logs.history),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
              children: [
                if (available.isNotEmpty) ...[
                  FilledButton.tonalIcon(
                    onPressed: create,
                    icon: const Icon(Icons.add),
                    label: Text(s.create),
                  ),
                  const SizedBox(height: 12),
                ],
                if (saved.hasError || repos.hasError)
                  TextButton.icon(
                    onPressed: () => revision.value++,
                    icon: const Icon(Icons.refresh),
                    label: Text(
                      repos.hasError
                          ? t.githubApp.loadFailed
                          : s.draftLoadFailed,
                    ),
                  ),
                if (config.isNotEmpty && repos.hasData) ...[
                  Text(s.drafts, style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  for (final draft in config)
                    if (available[draft.repositoryId] case final repo?)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Material(
                          color: theme.colorScheme.surfaceContainerLowest,
                          borderRadius: BorderRadius.circular(16),
                          clipBehavior: Clip.antiAlias,
                          child: ListTile(
                            leading: const Icon(Icons.edit_outlined),
                            title: Text(draft.spec.name),
                            subtitle: Text('${repo.name} · ${draft.path}'),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => edit(repo, draft),
                          ),
                        ),
                      ),
                  if (selected != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(s.recent, style: theme.textTheme.titleMedium),
                    ),
                ],
                if (selected case final job?) ...[
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          team.name,
                          style: theme.textTheme.titleSmall,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Flexible(
                        flex: 2,
                        child: PopupMenuButton<(String?, String)>(
                          tooltip: t.settings.flows,
                          initialValue: (job.repository, job.name),
                          onSelected: (value) => selection.value = value,
                          itemBuilder: (_) => [
                            for (final entry in flows.entries)
                              PopupMenuItem(
                                value: entry.key,
                                child: ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(entry.value.name),
                                  subtitle: entry.value.repository == null
                                      ? null
                                      : Text(entry.value.repository!),
                                ),
                              ),
                          ],
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: Container(
                              constraints: const BoxConstraints(minHeight: 40),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              decoration: BoxDecoration(
                                color: theme.colorScheme.surfaceContainerLowest,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: theme.colorScheme.outlineVariant,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (job.repository != null) githubLogo(20),
                                  const SizedBox(width: 8),
                                  Flexible(
                                    child: Text(
                                      job.repository ?? job.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.labelLarge,
                                    ),
                                  ),
                                  const Icon(Icons.arrow_drop_down),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 34),
                  _RunFlow(
                    key: ValueKey(job.id),
                    api: api,
                    job: job,
                  ),
                ] else if (jobs.hasError)
                  TextButton(
                    onPressed: () => revision.value++,
                    child: Text(t.common.retry),
                  )
                else if (!jobs.hasData || (!repos.hasData && !repos.hasError))
                  const Center(child: CircularProgressIndicator())
                else if (repos.hasData && available.isEmpty) ...[
                  const SizedBox(height: 80),
                  githubLogo(40),
                  const SizedBox(height: 16),
                  Text(
                    team.name,
                    style: theme.textTheme.titleLarge,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(t.settings.connectionHint, textAlign: TextAlign.center),
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    onPressed: onConnections,
                    icon: const Icon(Icons.link),
                    label: Text(
                      connected.isEmpty
                          ? t.githubApp.connect
                          : t.githubApp.title,
                    ),
                  ),
                ] else if (config.isEmpty && available.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(s.draftHint, textAlign: TextAlign.center),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

FlowSettings _suggest(GitHubRepository repo, List<FlowDraft> drafts) {
  final paths = {
    for (final draft in drafts)
      if (draft.repositoryId == repo.repositoryId) draft.path,
  };
  final root = paths.isEmpty || paths.any((p) => p.startsWith('genuineci/'))
      ? 'genuineci'
      : 'openci';
  var suffix = '';
  for (var i = 2; paths.contains('$root/flutter_ci$suffix.dart'); i++) {
    suffix = '_$i';
  }
  final spec = FlowSpec(
    name: 'Flutter CI${suffix.replaceAll('_', ' ')}',
    branch: 'main',
    push: const [],
    pullRequest: const [FlowStep.analyze, FlowStep.test],
  );
  return (spec: spec, path: '$root/flutter_ci$suffix.dart');
}

class _RunFlow extends HookWidget {
  const _RunFlow({super.key, required this.api, required this.job});

  final SupabaseBuilds api;
  final BuildJob job;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final t = context.t;
    final revision = useState(0);
    final detail = useStream(
      useMemoized(() => api.detail(job.id), [api, job.id, revision.value]),
      preserveState: false,
    );
    final current = detail.data?.job ?? job;
    final status = ChipStatus.from(current.status);
    void open([String? stepId]) => Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => SupabaseBuildDetailPage(
          api: api,
          jobId: job.id,
          initialStepId: stepId,
        ),
      ),
    );

    Widget card(Widget icon, String title, String hint, VoidCallback onTap) =>
        Material(
          color: colors.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            horizontalTitleGap: 16,
            minTileHeight: 72,
            leading: icon,
            title: Text(title, style: theme.textTheme.titleMedium),
            subtitle: Text(hint),
            trailing: const Icon(Icons.chevron_right),
            onTap: onTap,
          ),
        );

    Widget stepCard(BuildStep step) {
      final state = ChipStatus.from(step.status);
      return card(
        CircleAvatar(
          backgroundColor: state.failed
              ? colors.tertiaryContainer
              : colors.secondaryContainer,
          child: Icon(state.icon, color: state.color(colors)),
        ),
        t.logs.step(number: step.position),
        state.label(t),
        () => open(step.id),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        card(
          CircleAvatar(
            backgroundColor: colors.surfaceContainer,
            child: job.repository == null ? Icon(status.icon) : githubLogo(22),
          ),
          [if (job.runNumber != null) '#${job.runNumber}', job.name].join('  '),
          [
            if (job.pullRequest != null) 'PR #${job.pullRequest}',
            ?job.branch,
            status.label(t),
          ].join('  ·  '),
          open,
        ),
        if (detail.hasError)
          TextButton(
            onPressed: () => revision.value++,
            child: Text(t.common.retry),
          )
        else if (detail.data == null)
          const LinearProgressIndicator()
        else
          for (final step in detail.data!.steps) ...[
            SizedBox(
              height: 38,
              child: Icon(Icons.south, color: colors.outline),
            ),
            stepCard(step),
          ],
      ],
    );
  }
}
