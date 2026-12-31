import 'dart:async';

import 'package:dashboard/app_strings.dart';
import 'package:dashboard/settings/language_selector.dart';
import 'package:dashboard/team/supabase_teams.dart';
import 'package:dashboard/utilities/snack_bar_extension.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:http/http.dart' show ClientException;
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class SupabaseTeamsPage extends HookWidget {
  const SupabaseTeamsPage({
    super.key,
    required this.client,
    required this.user,
  });

  final SupabaseClient client;
  final User user;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final refresh = useState(0);
    final signingOut = useState(false);
    final request = useMemoized(
      () => fetchSupabaseTeams(client),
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

    final content = CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              t.team.myTeams,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            subtitle: Text(user.email ?? ''),
            trailing: IconButton(
              tooltip: t.common.reload,
              onPressed: loading ? null : reload,
              icon: const Icon(Icons.refresh),
            ),
          ),
        ),
        if (loading)
          const SliverToBoxAdapter(child: LinearProgressIndicator())
        else if (teams.error case final error?)
          SliverToBoxAdapter(
            child: Column(
              children: [
                Text(_errorMessage(error, t), textAlign: TextAlign.center),
                TextButton(onPressed: reload, child: Text(t.common.retry)),
              ],
            ),
          )
        else if (teams.requireData.isEmpty)
          SliverToBoxAdapter(
            child: ListTile(
              leading: const Icon(Icons.group_outlined),
              title: Text(t.team.noTeams),
            ),
          )
        else
          SliverList.separated(
            itemCount: teams.requireData.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (context, index) {
              final team = teams.requireData[index];
              return ListTile(
                key: ValueKey(team.id),
                leading: const Icon(Icons.group_outlined),
                title: Text(team.name),
              );
            },
          ),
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
        title: const Text('GenuineCI'),
        actions: [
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
              padding: const EdgeInsets.symmetric(horizontal: 24),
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
