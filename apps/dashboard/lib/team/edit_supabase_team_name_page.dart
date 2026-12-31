import 'package:dashboard/app_strings.dart';
import 'package:dashboard/team/supabase_teams.dart';
import 'package:dashboard/utilities/snack_bar_extension.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class EditSupabaseTeamNamePage extends HookWidget {
  const EditSupabaseTeamNamePage({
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
    final controller = useTextEditingController(text: team.name);
    final focus = useFocusNode();
    final form = useMemoized(() => GlobalKey<FormState>());
    final saving = useState(false);
    final focused = useListenable(focus).hasFocus;
    final showClear = useListenable(controller).text.isNotEmpty && focused;

    Future<void> save() async {
      if (saving.value) return;
      focus.unfocus();
      if (!form.currentState!.validate()) return;
      saving.value = true;
      try {
        final updated = await renameSupabaseTeam(
          client,
          team.id,
          controller.text,
        );
        if (!context.mounted) return;
        if (updated) {
          Navigator.pop(context, true);
        } else {
          context.showSnackBarMessage(t.accessDenied);
        }
      } catch (_) {
        if (context.mounted) context.showSnackBarMessage(t.operationFailed);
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
        prefixIcon: const Icon(Icons.groups_outlined),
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
          title: Text(t.editName),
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
                      t.editNameHint,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 24),
                    field,
                    const SizedBox(height: 24),
                    FilledButton(
                      onPressed: saving.value ? null : save,
                      child: saving.value
                          ? const SizedBox.square(
                              dimension: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(t.saveChanges),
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
