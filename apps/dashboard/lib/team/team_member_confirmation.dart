import 'package:dashboard/app_strings.dart';
import 'package:dashboard/team/team_confirmation_dialog.dart';
import 'package:material_ui/material_ui.dart';

Future<bool?> confirmTeamMemberChange(
  BuildContext context, {
  required String teamName,
  required String email,
  required bool removing,
}) {
  final t = context.t;
  return showTeamConfirmationDialog(
    context,
    icon: removing
        ? Icons.person_remove_outlined
        : Icons.person_add_alt_1_outlined,
    title: removing ? t.team.removeMember : t.team.confirmAdd,
    message: removing
        ? t.team.removeMemberConfirm(name: email, teamName: teamName)
        : '$email\n${t.team.accessAfterAdd(teamName: teamName)}',
    confirmLabel: removing ? t.common.delete : t.team.addMember,
    destructive: removing,
  );
}
