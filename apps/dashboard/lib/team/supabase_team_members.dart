import 'package:dashboard/app_strings.dart';
import 'package:dashboard/team/supabase_invite_member_page.dart';
import 'package:dashboard/team/supabase_team_card.dart';
import 'package:dashboard/team/supabase_teams.dart';
import 'package:dashboard/team/team_member_confirmation.dart';
import 'package:dashboard/utilities/snack_bar_extension.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class SupabaseTeamMembers extends HookWidget {
  const SupabaseTeamMembers({
    super.key,
    required this.client,
    required this.team,
    required this.userId,
    required this.displayName,
  });

  final SupabaseClient client;
  final SupabaseTeam team;
  final String userId;
  final String displayName;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final refresh = useState(0);
    final removing = useState(false);
    final request = useMemoized(
      () => fetchSupabaseTeamMembers(client, team.id),
      [client, team.id, refresh.value],
    );
    final result = useFuture(request, preserveState: false);
    final members = result.data;

    String failure(Object? error, String fallback) => switch (error) {
      PostgrestException(code: '42501') ||
      AuthException() => t.team.accessDenied,
      _ => fallback,
    };

    Future<void> invite() async {
      final added = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => SupabaseInviteMemberPage(client: client, team: team),
        ),
      );
      if (added == null || !context.mounted) return;
      refresh.value++;
      if (added) context.showSnackBarMessage(t.team.memberAdded);
    }

    Future<void> remove(SupabaseTeamMember member) async {
      if (removing.value) return;
      removing.value = true;
      try {
        final confirmed = await confirmTeamMemberChange(
          context,
          teamName: team.name,
          email: member.email ?? member.userId,
          removing: true,
        );
        if (confirmed != true ||
            !context.mounted ||
            client.auth.currentUser?.id != userId) {
          return;
        }
        await removeSupabaseTeamMember(client, team.id, member.userId);
        if (!context.mounted) return;
        refresh.value++;
        context.showSnackBarMessage(t.team.removedSuccess);
      } catch (error) {
        if (!context.mounted) return;
        refresh.value++;
        context.showSnackBarMessage(failure(error, t.team.operationFailed));
      } finally {
        if (context.mounted) removing.value = false;
      }
    }

    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(top: 16, bottom: 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    t.team.members,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                TextButton.icon(
                  onPressed: members == null || removing.value ? null : invite,
                  icon: const Icon(Icons.person_add_alt_1_outlined, size: 24),
                  label: Text(t.common.invite),
                ),
              ],
            ),
          ),
        ),
        if (result.hasError)
          SliverList.list(
            children: [
              Text(
                failure(result.error, t.team.memberLoadFailed),
                textAlign: TextAlign.center,
              ),
              TextButton(
                onPressed: () => refresh.value++,
                child: Text(t.common.retry),
              ),
            ],
          )
        else if (members == null)
          const SliverToBoxAdapter(child: LinearProgressIndicator())
        else
          SliverList.builder(
            itemCount: members.length,
            itemBuilder: (context, index) {
              final member = members[index];
              final self = member.userId == userId;
              final email = Text(
                member.email ?? t.team.noEmail,
                overflow: TextOverflow.ellipsis,
                maxLines: self ? 1 : 2,
              );
              return SupabaseTeamCard(
                first: index == 0,
                last: index == members.length - 1,
                child: ListTile(
                  key: ValueKey(member.userId),
                  minTileHeight: self ? 68 : 56,
                  horizontalTitleGap: 12,
                  leading: self
                      ? CircleAvatar(child: Text(displayName.characters.first))
                      : CircleAvatar(
                          backgroundColor: colors.surfaceContainer,
                          foregroundColor: colors.onSurfaceVariant,
                          child: const Icon(Icons.person_outline),
                        ),
                  title: self
                      ? Row(
                          children: [
                            Flexible(
                              child: Text(
                                displayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Text(
                              '(${t.team.you})',
                              style: theme.textTheme.bodyMedium,
                            ),
                          ],
                        )
                      : email,
                  subtitle: self ? email : null,
                  trailing: self
                      ? null
                      : IconButton(
                          tooltip: t.team.removeMember,
                          icon: const Icon(Icons.person_remove_outlined),
                          onPressed: removing.value
                              ? null
                              : () => remove(member),
                        ),
                ),
              );
            },
          ),
      ],
    );
  }
}
