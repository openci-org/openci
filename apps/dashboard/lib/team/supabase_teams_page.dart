import 'dart:async';

import 'package:dashboard/app_strings.dart';
import 'package:dashboard/settings/language_selector.dart';
import 'package:dashboard/team/supabase_team_name_page.dart';
import 'package:dashboard/team/supabase_teams.dart';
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
    final setup = useRef(true);
    final refresh = useState(0);
    final signingOut = useState(false);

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
    final loading = teams.connectionState != ConnectionState.done;

    Future<void> signOut() async {
      if (signingOut.value) return;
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
              return _TeamCard(
                first: index == 0,
                last: index == visible.length - 1,
                child: ListTile(
                  key: ValueKey(team.id),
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
          SliverList.list(
            children: [
              const SizedBox(height: 32),
              Text(t.team.members, style: theme.textTheme.titleMedium),
              const SizedBox(height: 18),
              _TeamCard(
                child: ListTile(
                  minTileHeight: 68,
                  horizontalTitleGap: 12,
                  leading: CircleAvatar(
                    child: Text(displayName.characters.first),
                  ),
                  title: Row(
                    children: [
                      Flexible(
                        child: Text(
                          displayName,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        '(${t.team.you})',
                        style: theme.textTheme.bodyMedium,
                      ),
                    ],
                  ),
                  subtitle: Text(
                    user.email ?? '',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(t.team.settings, style: theme.textTheme.titleMedium),
              const SizedBox(height: 12),
              _TeamCard(
                child: ListTile(
                  contentPadding: const EdgeInsets.only(left: 16, right: 8),
                  minTileHeight: 64,
                  horizontalTitleGap: 12,
                  minLeadingWidth: 24,
                  leading: Icon(
                    Icons.groups_outlined,
                    color: colors.onPrimaryContainer,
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
            ],
          ),
        ],
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: LanguageSelector(),
          ),
        ),
      ],
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(t.team.management),
        centerTitle: false,
        toolbarHeight: 64,
        actions: [
          IconButton(
            tooltip: t.common.reload,
            onPressed: loading ? null : reload,
            icon: const Icon(Icons.refresh),
          ),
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

  String _errorMessage(Object error, Translations t) => switch (error) {
    ClientException() ||
    TimeoutException() ||
    AuthRetryableFetchException() => t.common.networkFailed,
    AuthException() ||
    PostgrestException(
      code: '42501' || '401' || '403' || 'PGRST301' || 'PGRST302' || 'PGRST303',
    ) => t.team.accessDenied,
    _ => t.settings.teamLoadFailed,
  };
}

class _TeamCard extends StatelessWidget {
  const _TeamCard({required this.child, this.first = true, this.last = true});

  final Widget child;
  final bool first;
  final bool last;

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surfaceContainerLow,
    borderRadius: BorderRadius.vertical(
      top: first ? const Radius.circular(16) : Radius.zero,
      bottom: last ? const Radius.circular(16) : Radius.zero,
    ),
    clipBehavior: Clip.antiAlias,
    child: child,
  );
}
