import 'package:dashboard/app_strings.dart';
import 'package:dashboard/github/github_team_section.dart';
import 'package:dashboard/team/supabase_teams.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class DashboardConnections extends StatelessWidget {
  const DashboardConnections({
    super.key,
    required this.client,
    required this.team,
    required this.onTeams,
    required this.onSecrets,
  });

  final SupabaseClient client;
  final SupabaseTeam team;
  final VoidCallback onTeams;
  final VoidCallback onSecrets;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = context.t;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 20,
        title: Text(t.settings.connections),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 16),
              children: [
                InkWell(
                  onTap: onTeams,
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          team.name,
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w500,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const Icon(Icons.expand_more),
                    ],
                  ),
                ),
                GitHubTeamSection(
                  client: client,
                  team: team,
                  onSwitchTeam: onTeams,
                  servicesTitle: t.settings.services,
                  secretsTile: ListTile(
                    minLeadingWidth: 24,
                    leading: Icon(
                      Icons.lock_outline,
                      color: theme.colorScheme.primary,
                    ),
                    title: Text(
                      t.secrets.management,
                      style: theme.textTheme.titleMedium,
                    ),
                    subtitle: Text(t.secrets.managementHint),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: onSecrets,
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.lock_outline,
                      size: 18,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        t.secrets.valueHint,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
