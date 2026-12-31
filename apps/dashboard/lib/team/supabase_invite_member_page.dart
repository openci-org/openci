import 'package:dashboard/app_strings.dart';
import 'package:dashboard/team/supabase_team_card.dart';
import 'package:dashboard/team/supabase_teams.dart';
import 'package:dashboard/team/team_member_confirmation.dart';
import 'package:dashboard/utilities/snack_bar_extension.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

enum _InviteError { invalid, duplicate, unregistered, unverified, unavailable }

class SupabaseInviteMemberPage extends HookWidget {
  const SupabaseInviteMemberPage({
    super.key,
    required this.client,
    required this.team,
  });

  final SupabaseClient client;
  final SupabaseTeam team;

  @override
  Widget build(BuildContext context) {
    final t = context.t.team;
    final theme = Theme.of(context);
    final input = useListenable(useTextEditingController());
    final focus = useListenable(useFocusNode());
    final error = useState<_InviteError?>(null);
    final saving = useState(false);
    final confirming = useRef(false);
    final hint = switch (error.value) {
      _InviteError.unregistered => t.registrationHint,
      _InviteError.unverified => t.verificationHint,
      _ => null,
    };

    Future<void> review() async {
      if (saving.value || confirming.value) return;
      focus.unfocus();
      final email = input.text.trim().toLowerCase();
      if (email.length > 320 ||
          !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
        error.value = _InviteError.invalid;
        return;
      }
      final userId = client.auth.currentUser?.id;
      confirming.value = true;
      final confirmed = await confirmTeamMemberChange(
        context,
        teamName: team.name,
        email: email,
        removing: false,
      );
      confirming.value = false;
      if (confirmed != true || !context.mounted) return;
      if (userId == null || client.auth.currentUser?.id != userId) {
        context.showSnackBarMessage(t.accessDenied);
        return;
      }
      saving.value = true;
      error.value = null;
      try {
        await addSupabaseTeamMember(client, team.id, email);
        if (context.mounted) Navigator.pop(context, true);
      } on PostgrestException catch (e) {
        if (!context.mounted) return;
        error.value = switch (e.message) {
          'invalid_email' => _InviteError.invalid,
          'member_already_added' => _InviteError.duplicate,
          'member_not_registered' => _InviteError.unregistered,
          'member_email_not_verified' => _InviteError.unverified,
          'member_unavailable' => _InviteError.unavailable,
          _ => null,
        };
        if (error.value == null) {
          context.showSnackBarMessage(
            e.code == '42501' ? t.accessDenied : t.operationFailed,
          );
        }
      } catch (_) {
        if (context.mounted) context.showSnackBarMessage(t.operationFailed);
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    return PopScope(
      canPop: !saving.value,
      child: Scaffold(
        appBar: AppBar(
          title: Text(t.inviteMember),
          leading: saving.value
              ? const IconButton(onPressed: null, icon: BackButtonIcon())
              : null,
          centerTitle: false,
          titleSpacing: 8,
          toolbarHeight: 64,
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: ListView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 24,
                ),
                children: [
                  SupabaseTeamCard(
                    child: ListTile(
                      minTileHeight: 56,
                      horizontalTitleGap: 12,
                      minLeadingWidth: 24,
                      leading: Icon(
                        Icons.groups_outlined,
                        color: theme.colorScheme.primary,
                      ),
                      title: Text(
                        team.name,
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    t.inviteHint,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 24),
                  TextField(
                    controller: input,
                    focusNode: focus,
                    enabled: !saving.value,
                    keyboardType: TextInputType.emailAddress,
                    autocorrect: false,
                    onChanged: (_) => error.value = null,
                    onSubmitted: (_) => review(),
                    decoration: InputDecoration(
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      labelText: t.inviteEmail,
                      prefixIcon: const Icon(Icons.mail_outline),
                      prefixIconConstraints: const BoxConstraints(minWidth: 56),
                      suffixIcon: focus.hasFocus && input.text.isNotEmpty
                          ? IconButton(
                              tooltip: MaterialLocalizations.of(
                                context,
                              ).deleteButtonTooltip,
                              icon: const Icon(Icons.close),
                              onPressed: () {
                                input.clear();
                                error.value = null;
                              },
                            )
                          : null,
                      errorMaxLines: 3,
                      errorText: switch (error.value) {
                        _InviteError.invalid => t.invalidAddress,
                        _InviteError.duplicate => t.alreadyMember,
                        _InviteError.unregistered => t.unregisteredEmail,
                        _InviteError.unverified => t.unverifiedEmail,
                        _InviteError.unavailable => t.memberUnavailable,
                        null => null,
                      },
                    ),
                  ),
                  if (hint != null) ...[
                    const SizedBox(height: 20),
                    Text(
                      hint,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  const SizedBox(height: 24),
                  if (error.value == _InviteError.duplicate)
                    FilledButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: Text(t.backToMembers),
                    )
                  else
                    FilledButton(
                      onPressed: saving.value ? null : review,
                      child: saving.value
                          ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(hint != null ? t.tryAgain : t.reviewInvite),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
