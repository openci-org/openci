import 'package:dashboard/app_strings.dart';
import 'package:dashboard/team/supabase_teams.dart';
import 'package:dashboard/utilities/snack_bar_extension.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

class SupabaseTeamNamePage extends HookWidget {
  const SupabaseTeamNamePage({
    super.key,
    required this.client,
    this.team,
  });

  final SupabaseClient client;
  final SupabaseTeam? team;

  @override
  Widget build(BuildContext context) {
    final t = context.t.team;
    final theme = Theme.of(context);
    final editing = team;
    final creating = editing == null;
    final requestId = useMemoized(() => const Uuid().v4());
    final controller = useTextEditingController(text: editing?.name);
    final focus = useFocusNode();
    final form = useMemoized(() => GlobalKey<FormState>());
    final saving = useState(false);
    final failed = useState(false);
    final focused = useListenable(focus).hasFocus;
    final showClear = useListenable(controller).text.isNotEmpty && focused;

    Future<void> save() async {
      if (saving.value) return;
      focus.unfocus();
      if (!form.currentState!.validate()) return;
      saving.value = true;
      failed.value = false;
      try {
        if (editing == null) {
          final id = await createSupabaseTeam(
            client,
            requestId,
            controller.text,
          );
          if (context.mounted) Navigator.pop(context, id);
          return;
        }
        final updated = await renameSupabaseTeam(
          client,
          editing.id,
          controller.text,
        );
        if (!context.mounted) return;
        if (updated) {
          Navigator.pop(context, editing.id);
        } else {
          context.showSnackBarMessage(t.accessDenied);
        }
      } catch (_) {
        if (!context.mounted) return;
        if (creating) {
          failed.value = true;
        } else {
          context.showSnackBarMessage(t.operationFailed);
        }
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    final field = TextFormField(
      controller: controller,
      focusNode: focus,
      enabled: !saving.value,
      decoration: InputDecoration(
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        labelText: t.teamName,
        prefixIcon: Icon(
          creating ? Icons.group_add_outlined : Icons.groups_outlined,
        ),
        prefixIconConstraints: const BoxConstraints(minWidth: 56),
        suffixIcon: showClear
            ? IconButton(
                tooltip: MaterialLocalizations.of(context).deleteButtonTooltip,
                onPressed: saving.value ? null : controller.clear,
                icon: const Icon(Icons.close),
              )
            : null,
      ),
      validator: (text) =>
          text == null || text.trim().isEmpty ? t.enterTeamName : null,
      autovalidateMode: AutovalidateMode.onUserInteractionIfError,
      onFieldSubmitted: (_) => save(),
    );

    return PopScope(
      canPop: !saving.value,
      child: Scaffold(
        appBar: AppBar(
          title: Text(creating ? t.newTeamTitle : t.editName),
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
              child: Form(
                key: form,
                child: ListView(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 24,
                  ),
                  children: [
                    Text(
                      creating ? t.newTeamHint : t.editNameHint,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 24),
                    field,
                    if (failed.value) ...[
                      const SizedBox(height: 24),
                      Row(
                        children: [
                          Icon(
                            Icons.error_outline,
                            size: 20,
                            color: theme.colorScheme.error,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              t.creationFailed,
                              style: TextStyle(color: theme.colorScheme.error),
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 24),
                    FilledButton.icon(
                      onPressed: saving.value ? null : save,
                      icon: saving.value
                          ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : null,
                      label: Text(switch ((
                        creating,
                        saving.value,
                        failed.value,
                      )) {
                        (false, _, _) => t.saveChanges,
                        (_, true, _) => t.creating,
                        (_, _, true) => t.tryAgain,
                        _ => t.create,
                      }),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
