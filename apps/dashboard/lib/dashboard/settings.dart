import 'package:dashboard/app_locale_provider.dart';
import 'package:dashboard/app_strings.dart';
import 'package:dashboard/dashboard/navigation.dart';
import 'package:dashboard/github/github_layout.dart';
import 'package:dashboard/settings/language_selector.dart';
import 'package:dashboard/team/supabase_team_card.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

class DashboardSettings extends ConsumerWidget {
  const DashboardSettings({
    super.key,
    required this.teamName,
    required this.onTeams,
    required this.onNavigate,
    required this.onSignOut,
    required this.onSecrets,
    this.adminEntry,
    this.onBilling,
  });

  final String teamName;
  final VoidCallback onTeams;
  final VoidCallback onSecrets;
  final ValueChanged<DashboardTab> onNavigate;
  final VoidCallback? onSignOut;
  final Widget? adminEntry;
  final VoidCallback? onBilling;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.t;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final language = switch (ref.watch(localePreferenceProvider)) {
      AppLocale.en => 'English',
      AppLocale.ja => '日本語',
      null => t.language.system,
    };

    Widget group(String title, List<Widget> rows) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        SupabaseTeamCard(child: Column(children: rows)),
      ],
    );

    Widget tile(Widget icon, String title, String? hint, VoidCallback? onTap) =>
        ListTile(
          minTileHeight: hint == null ? 56 : 72,
          horizontalTitleGap: 16,
          minLeadingWidth: 24,
          contentPadding: const EdgeInsets.symmetric(horizontal: 16),
          iconColor: colors.primary,
          leading: icon,
          title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: hint == null ? null : Text(hint),
          trailing: Icon(Icons.chevron_right, color: colors.onSurfaceVariant),
          enabled: onTap != null,
          onTap: onTap,
        );

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 20,
        title: Text(t.settings.title),
        actionsPadding: const EdgeInsets.only(right: 8),
        actions: [?adminEntry],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                group(t.team.selectTeamLabel, [
                  tile(
                    const Icon(Icons.groups_outlined),
                    teamName,
                    t.githubApp.switchTeam,
                    onTeams,
                  ),
                  if (onBilling != null)
                    tile(
                      const Icon(Icons.schedule),
                      t.billing.title,
                      t.billing.hint,
                      onBilling,
                    ),
                ]),
                const SizedBox(height: 20),
                group(t.settings.repositories, [
                  tile(
                    const Icon(Icons.account_tree_outlined),
                    t.settings.flows,
                    t.settings.flowHint,
                    () => onNavigate(DashboardTab.flows),
                  ),
                  tile(
                    githubLogo(),
                    t.githubApp.title,
                    t.githubApp.entry,
                    () => onNavigate(DashboardTab.connections),
                  ),
                  tile(
                    const Icon(Icons.lock_outline),
                    t.secrets.management,
                    t.secrets.managementHint,
                    onSecrets,
                  ),
                ]),
                const SizedBox(height: 20),
                group(t.settings.appAccount, [
                  tile(
                    const Icon(Icons.language),
                    t.language.label,
                    language,
                    () => showLanguageSelector(context),
                  ),
                  tile(
                    const Icon(Icons.person_outline),
                    t.settings.logout,
                    null,
                    onSignOut,
                  ),
                ]),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
