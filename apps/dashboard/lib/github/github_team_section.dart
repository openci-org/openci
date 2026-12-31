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
  });
  final SupabaseClient client;
  final SupabaseTeam team;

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

    Future<void> open([GitHubRepository? repo, bool renew = false]) async {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => GitHubAppPage(
            api: api,
            team: team,
            repository: repo,
            reauthorize: renew,
          ),
        ),
      );
      if (context.mounted) refresh.value++;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 20),
        Text(t.title, style: theme.textTheme.titleMedium),
        const SizedBox(height: 12),
        if (result.hasError)
          ListTile(
            title: Text(t.loadFailed),
            trailing: TextButton(
              onPressed: () => refresh.value++,
              child: Text(context.t.common.retry),
            ),
          )
        else if (result.data case final repos?)
          if (repos.isEmpty)
            GitHubCard([
              GitHubTile(
                Icons.link,
                t.connect,
                t.pick,
                logo: true,
                onTap: open,
              ),
            ])
          else
            for (final repo in repos) ...[
              SupabaseTeamCard(
                child: ListTile(
                  leading: githubLogo(),
                  title: Text('${repo.name}  ·  ${repo.branch}'),
                ),
              ),
              if (repo.needsAuthorization) ...[
                const SizedBox(height: 12),
                SupabaseTeamCard(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.error_outline,
                              size: 20,
                              color: theme.colorScheme.error,
                            ),
                            const SizedBox(width: 12),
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
                        const SizedBox(height: 8),
                        FilledButton.icon(
                          onPressed: () => open(repo, true),
                          icon: const Icon(Icons.open_in_new, size: 18),
                          label: Text(t.renew),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              GitHubCard([
                GitHubTile(
                  Icons.link,
                  t.title,
                  repo.needsAuthorization ? t.repoAccess : t.entry,
                  onTap: () => open(repo),
                ),
              ]),
              const SizedBox(height: 12),
            ]
        else
          const LinearProgressIndicator(),
      ],
    );
  }
}
