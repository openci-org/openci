import 'dart:async';

import 'package:dashboard/admin/admin_dashboard.dart';
import 'package:dashboard/admin/admin_data.dart';
import 'package:dashboard/app_strings.dart';
import 'package:dashboard/billing/supabase_billing_page.dart';
import 'package:dashboard/build_logs/supabase_builds.dart';
import 'package:dashboard/build_logs/supabase_builds_page.dart';
import 'package:dashboard/dashboard/connections.dart';
import 'package:dashboard/dashboard/flows.dart';
import 'package:dashboard/dashboard/navigation.dart';
import 'package:dashboard/dashboard/settings.dart';
import 'package:dashboard/secret_manager/supabase_secrets_page.dart';
import 'package:dashboard/settings/language_selector.dart';
import 'package:dashboard/team/supabase_team_card.dart';
import 'package:dashboard/team/supabase_team_members.dart';
import 'package:dashboard/team/supabase_team_name_page.dart';
import 'package:dashboard/team/supabase_teams.dart';
import 'package:dashboard/team/team_confirmation_dialog.dart';
import 'package:dashboard/utilities/shared_preferences_provider.dart';
import 'package:dashboard/utilities/snack_bar_extension.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' show ClientException;
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class SupabaseTeamsPage extends HookConsumerWidget {
  const SupabaseTeamsPage({
    super.key,
    required this.client,
    required this.user,
  });

  final SupabaseClient client;
  final User user;

  String get _displayName {
    final name = user.userMetadata?['full_name'] ?? user.userMetadata?['name'];
    if (name is String && name.trim().isNotEmpty) return name.trim();
    final local = user.email?.split('@').first ?? '';
    if (local.isEmpty) return 'GenuineCI';
    return local.characters.first.toUpperCase() +
        local.characters.skip(1).toString();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.t;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final displayName = _displayName;
    final preferences = ref.watch(sharedPreferencesProvider);
    final selectionKey = 'genuineci.selectedTeam.${client.rest.url}.${user.id}';
    final selectedId = useState(preferences.getString(selectionKey));
    final tab = useState(DashboardTab.settings);
    final managingTeams = useState(false);
    final setup = useRef(true);
    final refresh = useState(0);
    final permission = useMemoized(
      () => isPlatformAdmin(client),
      [client, user.id, refresh.value],
    );
    final admin = useFuture(permission, preserveState: false).data == true;
    final signingOut = useState(false);
    final deleting = useState(false);

    Future<void> selectTeam(String? id) async {
      if (selectedId.value == id) return;
      selectedId.value = id;
      try {
        final saved = id == null
            ? await preferences.remove(selectionKey)
            : await preferences.setString(selectionKey, id);
        if (saved) return;
      } catch (_) {
        // The selection still works for this session.
      }
      if (context.mounted && selectedId.value == id) {
        context.showSnackBarMessage(t.team.selectionSaveFailed);
      }
    }

    final request = useMemoized(
      () async {
        final result = await fetchSupabaseTeams(
          client,
          initialTeamName: setup.value
              ? t.team.initialName(name: displayName)
              : null,
        );
        if (context.mounted &&
            !result.any((team) => team.id == selectedId.value)) {
          await selectTeam(result.firstOrNull?.id);
        }
        setup.value = false;
        return result;
      },
      [client, user.id, refresh.value],
    );
    final teams = useFuture(request, preserveState: false);
    final loading =
        deleting.value || teams.connectionState != ConnectionState.done;

    Future<void> signOut() async {
      if (signingOut.value) return;
      final confirmed = await showTeamConfirmationDialog(
        context,
        title: t.settings.confirmLogout,
        message: '$displayName\n${t.settings.logoutHint}',
        confirmLabel: t.settings.logout,
        destructive: false,
      );
      if (confirmed != true ||
          !context.mounted ||
          client.auth.currentUser?.id != user.id) {
        return;
      }
      signingOut.value = true;
      try {
        await client.auth.signOut();
      } catch (_) {
        if (context.mounted) {
          context.showSnackBarMessage(t.auth.operationFailed);
        }
      } finally {
        if (context.mounted) signingOut.value = false;
      }
    }

    void reload() => refresh.value++;

    final visible = teams.data ?? const <SupabaseTeam>[];
    final selected =
        visible.where((team) => team.id == selectedId.value).firstOrNull ??
        visible.firstOrNull;

    final billing = ref.watch(supabaseBillingUriProvider);
    void openBilling(SupabaseTeam team, {bool returned = false}) {
      Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => SupabaseBillingPage(
            client: client,
            teamId: team.id,
            teamName: team.name,
            returnedFromStripe: returned,
          ),
        ),
      );
    }

    final processedReturn = useRef(false);
    useEffect(() {
      final target = billing?.queryParametersAll['billing']?.singleOrNull;
      if (target == null || loading || processedReturn.value) return null;
      final team = visible.where((team) => team.id == target).firstOrNull;
      if (team == null) return null;
      processedReturn.value = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted && client.auth.currentUser?.id == user.id) {
          openBilling(team, returned: true);
        }
      });
      return null;
    }, [billing, teams.data, loading]);

    Future<void> openTeamForm([SupabaseTeam? team]) async {
      final id = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          builder: (_) => SupabaseTeamNamePage(client: client, team: team),
        ),
      );
      if (id == null || !context.mounted) return;
      unawaited(selectTeam(id));
      reload();
      context.showSnackBarMessage(
        team == null ? t.team.created : t.team.nameChanged,
      );
    }

    Future<void> showLastTeam() async {
      final create = await showTeamConfirmationDialog(
        context,
        icon: Icons.groups_outlined,
        title: t.team.lastTeamTitle,
        message: t.team.cannotDeleteLastTeam,
        cancelLabel: t.common.close,
        confirmLabel: t.team.newTeam,
        destructive: false,
      );
      if (create == true && context.mounted) await openTeamForm();
    }

    Future<void> deleteTeam(SupabaseTeam team) async {
      if (deleting.value || signingOut.value) return;
      if (visible.length == 1) return showLastTeam();
      final confirmed = await showTeamConfirmationDialog(
        context,
        icon: Icons.delete_outline_rounded,
        title: t.team.deleteTeamTitle,
        message: t.team.deleteTeamWarning(teamName: team.name),
        confirmLabel: t.team.confirmDeletion,
        destructive: true,
      );
      if (confirmed != true ||
          !context.mounted ||
          deleting.value ||
          client.auth.currentUser?.id != user.id) {
        return;
      }
      deleting.value = true;
      final bool deleted;
      try {
        deleted = await deleteSupabaseTeam(client, team.id);
      } catch (error) {
        if (!context.mounted) return;
        context.showSnackBarMessage(
          _errorMessage(error, t, fallback: t.team.operationFailed),
        );
        return;
      } finally {
        if (context.mounted) {
          deleting.value = false;
          // Reconcile the selection even if the response was lost after deletion.
          reload();
        }
      }
      if (!context.mounted) return;
      if (!deleted) return showLastTeam();
      context.showSnackBarMessage(t.team.teamDeleted);
    }

    // Keep one selection and one team list while the management screen is open.
    // The route handles both the app bar and system back actions.
    void manageTeams() {
      if (managingTeams.value) return;
      managingTeams.value = true;
      ModalRoute.of(context)!.addLocalHistoryEntry(
        LocalHistoryEntry(
          onRemove: () {
            if (context.mounted) managingTeams.value = false;
          },
        ),
      );
    }

    void navigate(DashboardTab destination) => tab.value = destination;

    final api = useMemoized(
      () => selected == null ? null : SupabaseBuilds(client, selected.id),
      [client, selected?.id],
    );

    if (!managingTeams.value && selected != null && api != null) {
      void openSecrets() => Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => SupabaseSecretsPage(client: client, team: selected),
        ),
      );

      final usage = billing == null ? null : () => openBilling(selected);
      return DashboardNavigation(
        key: ValueKey(selected.id),
        tab: tab.value,
        onChanged: navigate,
        child: switch (tab.value) {
          DashboardTab.settings => DashboardSettings(
            teamName: selected.name,
            onTeams: manageTeams,
            onBilling: usage,
            onSecrets: openSecrets,
            onSignOut: signingOut.value ? null : signOut,
            onNavigate: navigate,
            adminEntry: admin ? AdminEntry(client: client) : null,
          ),
          DashboardTab.connections => DashboardConnections(
            client: client,
            team: selected,
            onTeams: manageTeams,
            onSecrets: openSecrets,
          ),
          DashboardTab.runs => SupabaseBuildsPage(
            api: api,
            teamName: selected.name,
            embedded: true,
            onUsage: usage,
          ),
          DashboardTab.flows => DashboardFlows(
            api: api,
            client: client,
            team: selected,
            onConnections: () => navigate(DashboardTab.connections),
            onRuns: () => navigate(DashboardTab.runs),
          ),
        },
      );
    }

    if (loading && !managingTeams.value) {
      return const Scaffold(
        body: SafeArea(child: LinearProgressIndicator()),
      );
    }

    final content = CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    t.team.myTeams,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                TextButton.icon(
                  onPressed: loading || teams.hasError || signingOut.value
                      ? null
                      : () => openTeamForm(),
                  icon: const Icon(Icons.add),
                  label: Text(t.team.newTeam),
                ),
              ],
            ),
          ),
        ),
        if (loading)
          const SliverToBoxAdapter(child: LinearProgressIndicator())
        else if (teams.error case final error?)
          SliverList.list(
            children: [
              Text(_errorMessage(error, t), textAlign: TextAlign.center),
              TextButton(onPressed: reload, child: Text(t.common.retry)),
            ],
          )
        else if (selected == null)
          SliverToBoxAdapter(
            child: ListTile(
              leading: const Icon(Icons.groups_outlined),
              title: Text(t.team.noTeams),
            ),
          )
        else ...[
          SliverList.builder(
            itemCount: visible.length,
            itemBuilder: (context, index) {
              final team = visible[index];
              return SupabaseTeamCard(
                first: index == 0,
                last: index == visible.length - 1,
                child: ListTile(
                  key: ValueKey(team.id),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                  minTileHeight: 60,
                  horizontalTitleGap: 12,
                  selected: team.id == selected.id,
                  selectedTileColor: colors.primaryContainer,
                  selectedColor: colors.onSurface,
                  leading: CircleAvatar(
                    backgroundColor: colors.surface,
                    foregroundColor: colors.primary,
                    child: const Icon(Icons.groups_outlined),
                  ),
                  title: Text(
                    team.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: team.id == selected.id
                      ? Icon(Icons.check, color: colors.primary)
                      : null,
                  onTap: () => selectTeam(team.id),
                ),
              );
            },
          ),
          SupabaseTeamMembers(
            key: ValueKey(selected.id),
            client: client,
            team: selected,
            userId: user.id,
            displayName: displayName,
          ),
          SliverList.list(
            children: [
              const SizedBox(height: 20),
              Text(t.team.settings, style: theme.textTheme.titleMedium),
              const SizedBox(height: 10),
              SupabaseTeamCard(
                last: false,
                child: ListTile(
                  contentPadding: const EdgeInsets.only(left: 16, right: 8),
                  minTileHeight: 64,
                  horizontalTitleGap: 12,
                  leading: SizedBox.square(
                    dimension: 40,
                    child: Icon(
                      Icons.groups_outlined,
                      color: colors.onPrimaryContainer,
                    ),
                  ),
                  title: Text(
                    t.team.teamName,
                    style: theme.textTheme.bodySmall,
                  ),
                  subtitle: Text(
                    selected.name,
                    style: theme.textTheme.bodyLarge,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: IconButton(
                    tooltip: t.team.editName,
                    icon: Icon(Icons.edit_outlined, color: colors.primary),
                    onPressed: () => openTeamForm(selected),
                  ),
                  onTap: () => openTeamForm(selected),
                ),
              ),
              SupabaseTeamCard(
                first: false,
                child: ListTile(
                  minTileHeight: 56,
                  horizontalTitleGap: 12,
                  leading: const SizedBox.square(
                    dimension: 40,
                    child: Icon(Icons.delete_outline_rounded),
                  ),
                  iconColor: colors.error,
                  textColor: colors.error,
                  title: Text(t.team.deleteSelectedTeam),
                  onTap: signingOut.value ? null : () => deleteTeam(selected),
                ),
              ),
            ],
          ),
        ],
        if (selected == null && !loading)
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 24),
                const LanguageSelector(),
                if (admin) AdminEntry(client: client),
              ],
            ),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 16)),
      ],
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(t.team.management),
        titleSpacing: managingTeams.value ? 8 : 20,
        actionsPadding: const EdgeInsets.only(right: 8),
        actions: [
          IconButton(
            tooltip: t.common.reload,
            onPressed: loading ? null : reload,
            icon: const Icon(Icons.refresh),
          ),
          if (selected == null && !loading)
            TextButton(
              onPressed: signingOut.value ? null : signOut,
              child: Text(t.settings.logout),
            ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: content,
            ),
          ),
        ),
      ),
    );
  }

  String _errorMessage(Object error, Translations t, {String? fallback}) =>
      switch (error) {
        ClientException() ||
        TimeoutException() ||
        AuthRetryableFetchException() => t.common.networkFailed,
        AuthException() ||
        PostgrestException(
          code: '42501' ||
              '401' ||
              '403' ||
              'PGRST301' ||
              'PGRST302' ||
              'PGRST303',
        ) => t.team.accessDenied,
        _ => fallback ?? t.settings.teamLoadFailed,
      };
}
