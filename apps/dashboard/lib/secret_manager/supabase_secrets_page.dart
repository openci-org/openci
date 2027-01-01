import 'package:dashboard/app_strings.dart';
import 'package:dashboard/secret_manager/supabase_secret_editor.dart';
import 'package:dashboard/secret_manager/supabase_secret_layout.dart';
import 'package:dashboard/secret_manager/supabase_secrets.dart';
import 'package:dashboard/team/supabase_teams.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class SupabaseSecretsPage extends HookWidget {
  const SupabaseSecretsPage({
    super.key,
    required this.client,
    required this.team,
  });

  final SupabaseClient client;
  final SupabaseTeam team;

  String _updated(BuildContext context, DateTime date) {
    final t = context.t.secrets;
    DateTime day(DateTime d) => DateTime.utc(d.year, d.month, d.day);
    return switch (day(DateTime.now()).difference(day(date)).inDays) {
      <= 0 => t.today,
      1 => t.yesterday,
      final n => t.daysAgo(days: n),
    };
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t.secrets;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final api = useMemoized(() => SupabaseSecrets(client, team.id), [
      client,
      team.id,
    ]);
    final refresh = useState(0);
    final request = useMemoized(api.list, [api, refresh.value]);
    final result = useFuture(request, preserveState: false);
    final secrets = result.data;

    Future<void> edit([TeamSecret? secret]) async {
      final changed = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) => SupabaseSecretEditor(
            api: api,
            teamName: team.name,
            secret: secret,
            taken: {
              for (final item in secrets!)
                if (item.id != secret?.id) item.name,
            },
          ),
        ),
      );
      if (context.mounted && changed == true) refresh.value++;
    }

    return SecretLayout(
      title: t.management,
      teamName: team.name,
      list: SliverList.separated(
        itemCount: secrets?.length ?? 0,
        separatorBuilder: (_, _) =>
            const Divider(indent: 16, endIndent: 24, height: 0),
        itemBuilder: (context, index) {
          final secret = secrets![index];
          return ListTile(
            minTileHeight: 72,
            contentPadding: const EdgeInsets.only(left: 16, right: 24),
            title: Text(
              secret.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(_updated(context, secret.updatedAt)),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => edit(secret),
          );
        },
      ),
      center: result.hasError
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  context.t.common.operationFailed,
                  textAlign: TextAlign.center,
                ),
                TextButton(
                  onPressed: () => refresh.value++,
                  child: Text(context.t.common.retry),
                ),
              ],
            )
          : secrets == null
          ? CircularProgressIndicator(semanticsLabel: t.loading)
          : secrets.isEmpty
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircleAvatar(
                  radius: 40,
                  backgroundColor: colors.primaryContainer,
                  foregroundColor: colors.onPrimaryContainer,
                  child: const Icon(Icons.key, size: 38),
                ),
                const SizedBox(height: 16),
                Text(
                  t.emptyTitle,
                  style: theme.textTheme.titleMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    t.emptyHint,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(height: 48),
              ],
            )
          : null,
      actions: [
        FilledButton.icon(
          onPressed: secrets == null ? null : edit,
          icon: const Icon(Icons.add, size: 18),
          label: Text(t.addTitle),
        ),
      ],
    );
  }
}
