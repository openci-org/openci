import 'package:dashboard/app_strings.dart';
import 'package:dashboard/dashboard/flow_drafts.dart';
import 'package:dashboard/dashboard/flow_spec.dart';
import 'package:dashboard/github/github_app_api.dart';
import 'package:dashboard/github/github_layout.dart';
import 'package:dashboard/utilities/snack_bar_extension.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

typedef FlowSettings = ({FlowSpec spec, String path});

class FlowSettingsSheet extends HookWidget {
  const FlowSettingsSheet({
    super.key,
    required this.repository,
    required this.initial,
    required this.creating,
  });

  final GitHubRepository repository;
  final FlowSettings initial;
  final bool creating;

  @override
  Widget build(BuildContext context) {
    final s = context.t.flowEditor;
    final name = useTextEditingController(text: initial.spec.name);
    final branch = useTextEditingController(
      text: creating ? repository.branch : initial.spec.branch,
    );
    final path = useTextEditingController(text: initial.path);
    final form = useMemoized(GlobalKey<FormState>.new);
    final theme = Theme.of(context);

    String? validate(FlowSpec Function() read, String message) {
      try {
        read();
        return null;
      } on FormatException {
        return message;
      }
    }

    void apply() {
      if (!form.currentState!.validate()) return;
      Navigator.pop<FlowSettings>(context, (
        spec: initial.spec.copyWith(
          name: name.text,
          branch: branch.text.trim(),
        ),
        path: path.text.trim(),
      ));
    }

    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          20,
          0,
          20,
          MediaQuery.viewInsetsOf(context).bottom + 20,
        ),
        child: Form(
          key: form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                creating ? s.create : s.details,
                style: theme.textTheme.headlineSmall,
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: githubLogo(),
                title: Text(repository.name),
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: name,
                decoration: InputDecoration(labelText: s.name),
                textInputAction: TextInputAction.next,
                validator: (_) => validate(
                  () => initial.spec.copyWith(name: name.text),
                  s.nameError,
                ),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: branch,
                decoration: InputDecoration(
                  labelText: s.branch,
                  errorMaxLines: 3,
                ),
                textInputAction: TextInputAction.next,
                autocorrect: false,
                validator: (_) => validate(
                  () => initial.spec.copyWith(branch: branch.text.trim()),
                  s.branchError,
                ),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: path,
                decoration: InputDecoration(
                  labelText: s.path,
                  errorMaxLines: 3,
                ),
                autocorrect: false,
                onFieldSubmitted: (_) => apply(),
                validator: (_) =>
                    FlowDrafts.validPath(path.text.trim()) ? null : s.pathError,
              ),
              const SizedBox(height: 12),
              Text(s.pathHint, style: theme.textTheme.bodySmall),
              const SizedBox(height: 24),
              FilledButton(
                onPressed: apply,
                child: Text(
                  creating
                      ? s.create
                      : MaterialLocalizations.of(context).okButtonLabel,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<FlowSettings?> editFlowSettings(
  BuildContext context,
  GitHubRepository repository,
  FlowSettings initial, {
  bool creating = false,
}) => showModalBottomSheet<FlowSettings>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  useSafeArea: true,
  constraints: const BoxConstraints(maxWidth: 600),
  builder: (_) => FlowSettingsSheet(
    repository: repository,
    initial: initial,
    creating: creating,
  ),
);

class FlowCode extends StatelessWidget {
  const FlowCode({super.key, required this.repository, required this.value});

  final GitHubRepository repository;
  final FlowSettings value;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final s = t.flowEditor;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final host = repository.host;
    final code = value.spec.code;
    final url = host != null && RegExp(r'^[a-zA-Z0-9.-]+$').hasMatch(host)
        ? Uri.https(host, '/${repository.name}')
        : null;

    Future<void> copy() async {
      try {
        await Clipboard.setData(ClipboardData(text: code));
        if (context.mounted) context.showSnackBarMessage(s.copied);
      } catch (_) {
        if (context.mounted) {
          context.showSnackBarMessage(t.common.operationFailed);
        }
      }
    }

    Future<void> open(Uri target) async {
      try {
        if (await launchUrl(target, mode: LaunchMode.externalApplication)) {
          return;
        }
      } catch (_) {
        // The code can still be copied when an external browser is unavailable.
      }
      if (context.mounted) {
        context.showSnackBarMessage(t.common.operationFailed);
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(Icons.description_outlined, color: colors.primary),
            const SizedBox(width: 8),
            Expanded(
              child: SelectableText(
                value.path,
                style: theme.textTheme.labelLarge,
              ),
            ),
            IconButton(
              tooltip: s.copy,
              onPressed: copy,
              icon: const Icon(Icons.copy),
            ),
          ],
        ),
        Material(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: colors.outlineVariant),
          ),
          color: colors.surfaceContainerLowest,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SelectableText(
                code,
                style: const TextStyle(
                  fontFamily: 'Roboto Mono',
                  fontSize: 13,
                  height: 1.6,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(s.pathHint),
        const SizedBox(height: 12),
        SelectableText(s.publishHint),
        const SizedBox(height: 16),
        FilledButton.tonalIcon(
          onPressed: copy,
          icon: const Icon(Icons.copy),
          label: Text(s.copy),
        ),
        if (url != null)
          TextButton.icon(
            onPressed: () => open(url),
            icon: const Icon(Icons.open_in_new),
            label: Text(s.openRepo),
          ),
      ],
    );
  }
}
