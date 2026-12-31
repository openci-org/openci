import 'package:dashboard/app_strings.dart';
import 'package:material_ui/material_ui.dart';

Future<bool?> showTeamConfirmationDialog(
  BuildContext context, {
  IconData? icon,
  required String title,
  required String message,
  required String confirmLabel,
  required bool destructive,
  String? cancelLabel,
}) {
  final theme = Theme.of(context);
  final colors = theme.colorScheme;
  return showDialog<bool>(
    context: context,
    barrierColor: colors.scrim.withValues(alpha: 0.32),
    builder: (context) => AlertDialog(
      scrollable: true,
      constraints: const BoxConstraints(maxWidth: 336),
      insetPadding: const EdgeInsets.all(24),
      icon: icon == null
          ? null
          : Icon(icon, color: destructive ? colors.error : colors.primary),
      title: Text(title),
      titleTextStyle: theme.textTheme.titleLarge,
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(cancelLabel ?? context.t.common.cancel),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          style: destructive
              ? TextButton.styleFrom(foregroundColor: colors.error)
              : null,
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
}
