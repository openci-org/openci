import 'package:dashboard/app_strings.dart';
import 'package:dashboard/github/github_app_api.dart';
import 'package:dashboard/github/github_app_page.dart';
import 'package:dashboard/github/github_layout.dart';
import 'package:dashboard/team/supabase_team_card.dart';
import 'package:dashboard/team/supabase_teams.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class GitHubTeamSection extends HookWidget {
  const GitHubTeamSection({
    super.key,
    required this.client,
    required this.team,
    required this.servicesTitle,
    required this.secretsTile,
    this.onSwitchTeam,
  });

  final SupabaseClient client;
  final SupabaseTeam team;
  final String servicesTitle;
  final Widget secretsTile;
  final VoidCallback? onSwitchTeam;

  @override
  Widget build(BuildContext context) {
    final t = context.t.githubApp;
    final theme = Theme.of(context);
    final api = useMemoized(() => GitHubAppApi(client, team.id), [
      client,
      team.id,
    ]);
    final refresh = useState(0);
    final request = useMemoized(api.connected, [api, refresh.value]);
    final result = useFuture(request, preserveState: false);
    final repos = result.data;
    final denied = repos?.any((repo) => repo.needsAuthorization) ?? false;
    final spacing = SizedBox(height: denied ? 8 : 16);

    Future<void> open([GitHubRepository? repo, bool renew = false]) async {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => GitHubAppPage(
            api: api,
            team: team,
            repository: repo,
            reauthorize: renew,
            onSwitchTeam: onSwitchTeam,
          ),
        ),
      );
      if (context.mounted) refresh.value++;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (repos != null)
          for (final repo in repos) ...[
            spacing,
            SupabaseTeamCard(
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                minTileHeight: 56,
                horizontalTitleGap: 12,
                leading: githubLogo(),
                title: Text(
                  '${repo.name}  ·  ${repo.branch}',
                  style: theme.textTheme.titleSmall,
                ),
                onTap: () => open(repo),
              ),
            ),
            if (repo.needsAuthorization) ...[
              spacing,
              _ReauthorizationNotice(onRenew: () => open(repo, true)),
            ],
          ],
        spacing,
        Text(servicesTitle, style: theme.textTheme.titleMedium),
        spacing,
        Material(
          color: theme.colorScheme.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: ListTileTheme.merge(
            contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            horizontalTitleGap: 16,
            minTileHeight: denied ? 64 : 72,
            minVerticalPadding: denied ? 10 : 14,
            child: Column(
              children: [
                if (result.hasError)
                  ListTile(
                    title: Text(t.loadFailed),
                    trailing: TextButton(
                      onPressed: () => refresh.value++,
                      child: Text(context.t.common.retry),
                    ),
                  )
                else if (repos == null)
                  const LinearProgressIndicator()
                else if (repos.isEmpty)
                  GitHubTile(
                    Icons.link,
                    t.connect,
                    t.pick,
                    logo: true,
                    onTap: open,
                  )
                else
                  for (final repo in repos)
                    GitHubTile(
                      Icons.link,
                      repos.length == 1 ? t.title : repo.name,
                      repo.needsAuthorization ? t.repoAccess : t.entry,
                      onTap: () => open(repo),
                    ),
                secretsTile,
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _ReauthorizationNotice extends StatelessWidget {
  const _ReauthorizationNotice({required this.onRenew});

  final VoidCallback onRenew;

  @override
  Widget build(BuildContext context) {
    final t = context.t.githubApp;
    final theme = Theme.of(context);
    return SupabaseTeamCard(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.error_outline,
                  size: 22,
                  color: theme.colorScheme.error,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    t.denied,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            FilledButton.icon(
              onPressed: onRenew,
              icon: const Icon(Icons.open_in_new, size: 18),
              label: Text(t.renew),
            ),
          ],
        ),
      ),
    );
  }
}
