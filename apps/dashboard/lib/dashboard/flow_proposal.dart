import 'package:dashboard/app_strings.dart';
import 'package:dashboard/dashboard/flow_spec.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

extension FlowStepLabel on FlowStep {
  String label(Translations t) => switch (this) {
    FlowStep.format => t.flowEditor.format,
    FlowStep.analyze => t.flowEditor.analyze,
    FlowStep.test => t.flowEditor.test,
    FlowStep.apk => t.flowEditor.apk,
    FlowStep.web => t.flowEditor.web,
    FlowStep.ios => t.flowEditor.ios,
  };
}

class FlowAi {
  FlowAi(this.client, this.teamId, this.repositoryId)
    : _user = client.auth.currentUser?.id;

  final SupabaseClient client;
  final String teamId;
  final int repositoryId;
  final String? _user;

  Future<FlowSpec> propose(FlowSpec spec, String instruction) async {
    void checkAccount() {
      if (_user == null || client.auth.currentUser?.id != _user) {
        throw AuthSessionMissingException();
      }
    }

    checkAccount();
    final result = await client.functions.invoke(
      'workflow-ai',
      body: {
        'teamId': teamId,
        'repositoryId': repositoryId,
        'instruction': instruction.trim(),
        'flow': spec.toJson()..remove('name'),
      },
    );
    checkAccount();
    final data = result.data;
    if (data case {
      'flow': final Map<String, dynamic> flow,
    } when flow.length == 3 && !flow.containsKey('name')) {
      return FlowSpec.fromJson({...flow, 'name': spec.name});
    }
    throw const FormatException();
  }
}

/// The only result of this route is a validated, explicitly accepted proposal.
/// Persistence and code generation belong to the editor.
class FlowProposalPage extends HookWidget {
  const FlowProposalPage({super.key, required this.ai, required this.spec});

  final FlowAi ai;
  final FlowSpec spec;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final s = t.flowEditor;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final input = useListenable(useTextEditingController());
    final busy = useState(false);
    final error = useState<String?>(null);
    final proposal = useState<FlowSpec?>(null);
    final proposed = proposal.value;
    final scroll = useScrollController();

    Future<void> send() async {
      if (busy.value || input.text.trim().isEmpty) return;
      FocusManager.instance.primaryFocus?.unfocus();
      error.value = null;
      busy.value = true;
      try {
        final value = await ai.propose(spec, input.text);
        if (!context.mounted) return;
        if (value.code == spec.code) {
          error.value = s.noChanges;
        } else {
          proposal.value = value;
          scroll.jumpTo(0);
        }
      } on FunctionException catch (e) {
        if (context.mounted) {
          error.value = switch (e.status) {
            503 => s.unavailable,
            429 => s.quota,
            422 => s.unsupported,
            _ => s.aiError,
          };
        }
      } catch (_) {
        if (context.mounted) error.value = s.aiError;
      } finally {
        if (context.mounted) busy.value = false;
      }
    }

    return Scaffold(
      appBar: AppBar(title: Text(s.update)),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: SingleChildScrollView(
              controller: scroll,
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    proposed == null ? s.request : s.review,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (proposed == null) ...[
                    TextField(
                      controller: input,
                      readOnly: busy.value,
                      minLines: 2,
                      maxLines: 5,
                      maxLength: 800,
                      decoration: InputDecoration(
                        hintText: s.example,
                        prefixIcon: const Icon(Icons.auto_awesome),
                      ),
                    ),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final example in [s.example, s.webExample])
                          ActionChip(
                            label: Text(example, maxLines: 2),
                            onPressed: busy.value
                                ? null
                                : () {
                                    input.text = example;
                                    error.value = null;
                                  },
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Text(s.current, style: theme.textTheme.titleMedium),
                  ] else
                    Material(
                      color: colors.primaryContainer,
                      borderRadius: BorderRadius.circular(16),
                      child: ListTile(
                        leading: const Icon(Icons.auto_awesome),
                        title: Text(input.text.trim()),
                        textColor: colors.onPrimaryContainer,
                      ),
                    ),
                  const SizedBox(height: 12),
                  _Changes(before: spec, after: proposed),
                  const SizedBox(height: 16),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.lock_outline, size: 18),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          proposed == null ? s.share : s.applyHint,
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                    ],
                  ),
                  if (error.value case final String message) ...[
                    const SizedBox(height: 16),
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        message,
                        style: TextStyle(color: colors.error),
                      ),
                    ),
                  ],
                  const SizedBox(height: 24),
                  if (proposed == null) ...[
                    FilledButton.icon(
                      onPressed: busy.value || input.text.trim().isEmpty
                          ? null
                          : send,
                      icon: busy.value
                          ? const SizedBox.square(
                              dimension: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.shield_outlined),
                      label: Text(busy.value ? s.thinking : s.ask),
                    ),
                    TextButton.icon(
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.edit_outlined),
                      label: Text(s.manual),
                    ),
                  ] else ...[
                    FilledButton.icon(
                      onPressed: () => Navigator.pop(context, proposed),
                      icon: const Icon(Icons.check),
                      label: Text(s.apply),
                    ),
                    TextButton(
                      onPressed: () {
                        proposal.value = null;
                        scroll.jumpTo(0);
                      },
                      child: Text(s.tryAgain),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Changes extends StatelessWidget {
  const _Changes({required this.before, this.after});

  final FlowSpec before;
  final FlowSpec? after;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final s = t.flowEditor;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    String steps(List<FlowStep> list) => list.isEmpty
        ? s.noSteps
        : list.map((step) => step.label(t)).join(' → ');

    final current = after ?? before;
    final rows = [
      (s.branch, before.branch, current.branch),
      (s.push, steps(before.push), steps(current.push)),
      (s.pr, steps(before.pullRequest), steps(current.pullRequest)),
    ];

    Widget group(bool changed) => Material(
      color: colors.surfaceContainerLow,
      borderRadius: BorderRadius.circular(16),
      child: Column(
        children: [
          for (final (title, from, to) in rows)
            if ((from != to) == changed)
              ListTile(
                title: Text(title),
                subtitle: changed
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '−  $from',
                            style: TextStyle(color: colors.error),
                          ),
                          const Divider(),
                          Text(
                            '+  $to',
                            style: TextStyle(color: colors.primary),
                          ),
                        ],
                      )
                    : Text(to),
              ),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (after != null) group(true),
        if (rows.any((e) => e.$2 == e.$3)) ...[
          if (after != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(0, 20, 0, 12),
              child: Text(s.unchanged, style: theme.textTheme.titleMedium),
            ),
          group(false),
        ],
        if (current.push.contains(FlowStep.ios) ||
            current.pullRequest.contains(FlowStep.ios))
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(s.mac, style: theme.textTheme.bodySmall),
          ),
      ],
    );
  }
}
