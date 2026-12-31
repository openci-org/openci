import 'package:dashboard/app_strings.dart';
import 'package:material_ui/material_ui.dart';

Future<bool?> confirmTeamMemberChange(
  BuildContext context, {
  required String teamName,
  required String email,
  required bool removing,
}) {
  final t = context.t;
  final theme = Theme.of(context);
  final colors = theme.colorScheme;
  return showDialog<bool>(
    context: context,
    barrierColor: colors.scrim.withValues(alpha: 0.32),
    builder: (context) => AlertDialog(
      scrollable: true,
      constraints: const BoxConstraints(maxWidth: 336),
      insetPadding: const EdgeInsets.all(24),
      icon: Icon(
        removing
            ? Icons.person_remove_outlined
            : Icons.person_add_alt_1_outlined,
        color: removing ? colors.error : colors.primary,
      ),
      title: Text(removing ? t.team.removeMember : t.team.confirmAdd),
      titleTextStyle: theme.textTheme.titleLarge,
      content: Text(
        removing
            ? t.team.removeMemberConfirm(name: email, teamName: teamName)
            : '$email\n${t.team.accessAfterAdd(teamName: teamName)}',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(t.common.cancel),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          style: removing
              ? TextButton.styleFrom(foregroundColor: colors.error)
              : null,
          child: Text(removing ? t.common.delete : t.team.addMember),
        ),
      ],
    ),
  );
}
