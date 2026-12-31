import 'dart:async';
import 'dart:convert';

import 'package:dashboard/app_strings.dart';
import 'package:dashboard/secret_manager/supabase_secret_layout.dart';
import 'package:dashboard/secret_manager/supabase_secrets.dart';
import 'package:dashboard/team/team_confirmation_dialog.dart';
import 'package:dashboard/utilities/snack_bar_extension.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void _insert(TextEditingController controller, String text) {
  final range = controller.selection.isValid
      ? controller.selection
      : TextSelection.collapsed(offset: controller.text.length);
  controller.value = TextEditingValue(
    text:
        range.textBefore(controller.text) +
        text +
        range.textAfter(controller.text),
    selection: TextSelection.collapsed(offset: range.start + text.length),
  );
}

class SupabaseSecretEditor extends HookWidget {
  const SupabaseSecretEditor({
    super.key,
    required this.api,
    required this.teamName,
    required this.secret,
    required this.taken,
  });

  final SupabaseSecrets api;
  final String teamName;
  final TeamSecret? secret;
  final Set<String> taken;

  @override
  Widget build(BuildContext context) {
    final t = context.t.secrets;
    final theme = Theme.of(context);
    final name = useState(secret?.name ?? '');
    final keyError = useState<String?>(null);
    final value = useTextEditingController();
    useListenable(value);
    final busy = useState(false);
    final valueFocus = useFocusNode();
    useListenable(valueFocus);
    final adding = secret == null;
    final hasValue = value.text.isNotEmpty;
    final multiline = value.text.contains(RegExp(r'[\r\n]'));
    final showPaste = valueFocus.hasFocus && !hasValue;
    final invalid =
        value.text.contains('\x00') || utf8.encode(value.text).length > 65536;
    final canSave =
        !busy.value &&
        name.value.isNotEmpty &&
        keyError.value == null &&
        !invalid &&
        (hasValue || (!adding && name.value != secret?.name));

    // Flutter strips newlines when pasting into an obscured text field.
    // Insert the unchanged clipboard text and lock multiline input until cleared.
    Future<void> paste() async {
      if (multiline || busy.value) return;
      final previous = value.value;
      try {
        final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
        if (!context.mounted ||
            busy.value ||
            previous != value.value ||
            text == null) {
          return;
        }
        _insert(value, text);
      } catch (_) {
        if (context.mounted) {
          context.showSnackBarMessage(context.t.common.operationFailed);
        }
      }
    }

    Future<void> editKey() async {
      final key = await Navigator.push<String>(
        context,
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => _SecretKeyPage(
            teamName: teamName,
            initial: name.value,
            taken: taken,
            error: keyError.value,
          ),
        ),
      );
      if (context.mounted && key != null) {
        name.value = key;
        keyError.value = null;
      }
    }

    Future<void> submit({bool delete = false}) async {
      if (busy.value) return;
      if (delete) {
        final confirmed = await showTeamConfirmationDialog(
          context,
          title: t.deleteTitle,
          message: t.deleteWarning(name: secret!.name),
          confirmLabel: context.t.team.confirmDeletion,
          destructive: true,
        );
        if (!context.mounted || confirmed != true) return;
      }
      busy.value = true;
      try {
        if (delete) {
          await api.delete(secret!.id);
        } else {
          await api.save(secret?.id, name.value, value.text);
        }
        if (!context.mounted) return;
        value.clear();
        Navigator.pop(context, true);
      } catch (error) {
        if (!context.mounted) return;
        switch (error) {
          case FunctionException(details: {'error': 'duplicate_name'}):
            keyError.value = t.duplicateKey;
          case FunctionException(status: 409, details: {'error': 'team_limit'}):
            context.showSnackBarMessage(t.teamLimit);
          case FunctionException(details: {'error': 'invalid_name'}):
            keyError.value = t.invalidKey;
          case FunctionException(details: {'error': 'invalid_value'}):
            context.showSnackBarMessage(t.invalidValue);
          case FunctionException(status: 401 || 403) ||
              AuthSessionMissingException():
            context.showSnackBarMessage(context.t.team.accessDenied);
          default:
            context.showSnackBarMessage(context.t.common.operationFailed);
        }
      } finally {
        if (context.mounted) busy.value = false;
      }
    }

    return SecretLayout(
      title: adding ? t.addTitle : t.editTitle,
      teamName: teamName,
      busy: busy.value,
      actions: [
        if (busy.value) const LinearProgressIndicator(),
        FilledButton(
          onPressed: canSave ? submit : null,
          child: Text(adding ? t.add : t.save),
        ),
        const SizedBox(height: 5),
        if (adding)
          TextButton(
            onPressed: busy.value ? null : () => Navigator.pop(context),
            child: Text(context.t.common.cancel),
          )
        else
          TextButton.icon(
            onPressed: busy.value ? null : () => submit(delete: true),
            style: TextButton.styleFrom(
              foregroundColor: theme.colorScheme.error,
            ),
            icon: const Icon(Icons.delete_outline, size: 18),
            label: Text(t.deleteSecret),
          ),
      ],
      children: [
        InkWell(
          onTap: busy.value ? null : editKey,
          child: _SecretField(
            label: 'Key',
            helper: adding
                ? t.keyHint
                : name.value != secret?.name
                ? t.renameHint
                : t.editKeyHint,
            error: keyError.value,
            child: Text(
              name.value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
        const SizedBox(height: 24),
        _SecretField(
          label: adding ? 'Value' : t.newValue,
          focus: valueFocus,
          helper: multiline
              ? t.pasted
              : showPaste
              ? t.pasteHint
              : adding
              ? t.valueHint
              : hasValue
              ? t.replaceValue
              : t.keepValue,
          error: invalid ? t.invalidValue : null,
          icon: const Icon(Icons.lock_outline),
          trailing: hasValue
              ? IconButton(
                  tooltip: t.clear,
                  onPressed: busy.value ? null : value.clear,
                  icon: const Icon(Icons.close),
                )
              : showPaste
              ? TextFieldTapRegion(
                  child: IconButton(
                    tooltip: MaterialLocalizations.of(context).pasteButtonLabel,
                    onPressed: paste,
                    icon: const Icon(Icons.content_paste),
                  ),
                )
              : null,
          child: Actions(
            actions: {
              PasteTextIntent: CallbackAction<PasteTextIntent>(
                onInvoke: (_) => paste(),
              ),
            },
            child: TextField(
              controller: value,
              readOnly: multiline,
              contextMenuBuilder: (_, state) =>
                  AdaptiveTextSelectionToolbar.buttonItems(
                    anchors: state.contextMenuAnchors,
                    buttonItems: [
                      for (final item in state.contextMenuButtonItems)
                        if (item.type == ContextMenuButtonType.paste)
                          item.copyWith(
                            onPressed: () {
                              state.hideToolbar();
                              unawaited(paste());
                            },
                          )
                        else
                          item,
                    ],
                  ),
              focusNode: valueFocus,
              enabled: !busy.value,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              autofillHints: null,
              decoration: null,
              onSubmitted: canSave ? (_) => submit() : null,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Text(
            t.teamAccessHint,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}

class _SecretKeyPage extends HookWidget {
  const _SecretKeyPage({
    required this.teamName,
    required this.initial,
    required this.taken,
    required this.error,
  });

  final String teamName;
  final String initial;
  final Set<String> taken;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final t = context.t.secrets;
    final theme = Theme.of(context);
    final key = useTextEditingController(text: initial);
    useListenable(key);
    final keyFocus = useFocusNode();
    final invalid =
        key.text.isNotEmpty &&
        !RegExp(r'^[A-Za-z_][A-Za-z0-9_.-]{0,254}$').hasMatch(key.text);
    final message = taken.contains(key.text)
        ? t.duplicateKey
        : invalid
        ? t.invalidKey
        : key.text == initial
        ? error
        : null;

    void done() {
      if (message == null && key.text.isNotEmpty) {
        Navigator.pop(context, key.text);
      }
    }

    return SecretLayout(
      title: t.enterKey,
      teamName: teamName,
      modal: true,
      actions: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Wrap(
              spacing: 8,
              children: [
                for (final character in ['_', '-', '.'])
                  FilledButton.tonal(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(56, 44),
                      padding: EdgeInsets.zero,
                      backgroundColor: theme.colorScheme.surfaceContainerHigh,
                      foregroundColor: theme.colorScheme.primary,
                    ),
                    onPressed: () => _insert(key, character),
                    child: Text(character),
                  ),
              ],
            ),
            TextButton(onPressed: key.clear, child: Text(t.clear)),
          ],
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: key.text.isEmpty ? null : done,
          icon: const Icon(Icons.check, size: 18),
          label: Text(t.done),
        ),
      ],
      children: [
        _SecretField(
          label: 'Key',
          error: message,
          focus: keyFocus,
          child: TextField(
            controller: key,
            focusNode: keyFocus,
            autofocus: true,
            autocorrect: false,
            enableSuggestions: false,
            textCapitalization: TextCapitalization.characters,
            decoration: null,
            onSubmitted: (_) => done(),
          ),
        ),
        const SizedBox(height: 16),
        Text(t.keySuggestions, style: theme.textTheme.titleSmall),
        const SizedBox(height: 8),
        Wrap(
          spacing: 10,
          children: [
            for (final suggestion in ['DEPLOY_TOKEN', 'API_KEY'])
              ActionChip(
                backgroundColor: theme.colorScheme.surfaceContainerLowest,
                labelStyle: theme.textTheme.bodyMedium,
                label: Text(suggestion),
                onPressed: () => key.text = suggestion,
              ),
          ],
        ),
      ],
    );
  }
}

class _SecretField extends StatelessWidget {
  const _SecretField({
    required this.label,
    this.helper,
    this.error,
    this.icon,
    this.focus,
    this.trailing,
    required this.child,
  });

  final String label;
  final String? helper;
  final String? error;
  final Widget? icon;
  final FocusNode? focus;
  final Widget? trailing;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final color = error == null ? colors.onSurfaceVariant : colors.error;
    final style = theme.textTheme.bodySmall?.copyWith(color: color);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: focus?.requestFocus,
          child: Container(
            padding: EdgeInsets.only(
              left: 15,
              right: trailing == null ? 15 : 3,
            ),
            constraints: const BoxConstraints(minHeight: 56),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: error == null ? colors.outlineVariant : colors.error,
              ),
            ),
            child: Row(
              children: [
                if (icon != null) ...[
                  IconTheme(
                    data: IconThemeData(color: color),
                    child: icon!,
                  ),
                  const SizedBox(width: 16),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ExcludeSemantics(child: Text(label, style: style)),
                      Semantics(
                        label: label,
                        child: DefaultTextStyle(
                          style: theme.textTheme.bodyLarge!,
                          child: child,
                        ),
                      ),
                    ],
                  ),
                ),
                ?trailing,
              ],
            ),
          ),
        ),
        if (error ?? helper case final hint?)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 5, 16, 0),
            child: Semantics(
              liveRegion: error != null,
              child: Text(hint, style: style),
            ),
          ),
      ],
    );
  }
}
