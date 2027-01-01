import 'package:dashboard/app_strings.dart';
import 'package:dashboard/dashboard/flow_drafts.dart';
import 'package:dashboard/dashboard/flow_proposal.dart';
import 'package:dashboard/dashboard/flow_settings.dart';
import 'package:dashboard/dashboard/flow_spec.dart';
import 'package:dashboard/github/github_app_api.dart';
import 'package:dashboard/github/github_layout.dart';
import 'package:dashboard/team/team_confirmation_dialog.dart';
import 'package:dashboard/utilities/snack_bar_extension.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

class FlowEditor extends HookWidget {
  const FlowEditor({
    super.key,
    required this.repository,
    required this.api,
    required this.ai,
    required this.initial,
    this.draft,
  });

  final GitHubRepository repository;
  final FlowDrafts api;
  final FlowAi ai;
  final FlowSettings initial;
  final FlowDraft? draft;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final s = t.flowEditor;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final original = useState(draft);
    final value = useState(initial);
    final spec = value.value.spec;
    final code = useState(false);
    final busy = useState(false);
    final dirty =
        original.value?.path != value.value.path ||
        original.value?.spec.code != spec.code;
    final scroll = useScrollController();

    Future<void> edit() async {
      final result = await editFlowSettings(context, repository, value.value);
      if (context.mounted && result != null) value.value = result;
    }

    Future<void> propose() async {
      final result = await Navigator.push<FlowSpec>(
        context,
        MaterialPageRoute(
          builder: (_) => FlowProposalPage(ai: ai, spec: spec),
        ),
      );
      if (context.mounted && result != null) {
        value.value = (spec: result, path: value.value.path);
        scroll.jumpTo(0);
      }
    }

    Future<void> persist({bool delete = false}) async {
      if (busy.value) return;
      if (delete) {
        final confirm = await showTeamConfirmationDialog(
          context,
          title: s.deleteDraft,
          message: s.deleteHint,
          confirmLabel: t.common.delete,
          destructive: true,
        );
        if (!context.mounted || confirm != true) return;
      }
      busy.value = true;
      try {
        if (delete) {
          await api.delete(original.value!);
          if (context.mounted) Navigator.pop(context);
        } else {
          final saved = await api.save(
            original: original.value,
            repositoryId: repository.repositoryId,
            path: value.value.path,
            spec: spec,
          );
          if (!context.mounted) return;
          original.value = saved;
        }
      } on FlowDraftConflict {
        if (context.mounted) context.showSnackBarMessage(s.conflict);
      } catch (_) {
        if (context.mounted) {
          context.showSnackBarMessage(t.common.operationFailed);
        }
      } finally {
        if (context.mounted) busy.value = false;
      }
    }

    void change(bool push, List<FlowStep> steps) {
      final nextPush = push ? steps : spec.push;
      final nextPr = push ? spec.pullRequest : steps;
      if (nextPush.isEmpty && nextPr.isEmpty) {
        context.showSnackBarMessage(s.lastStep);
        return;
      }
      value.value = (
        spec: spec.copyWith(push: nextPush, pullRequest: nextPr),
        path: value.value.path,
      );
    }

    return PopScope<void>(
      canPop: !busy.value && !dirty,
      onPopInvokedWithResult: (popped, _) async {
        if (popped || busy.value) return;
        final confirm = await showTeamConfirmationDialog(
          context,
          title: s.discardTitle,
          message: s.discardHint,
          confirmLabel: s.discard,
          destructive: true,
        );
        if (context.mounted && confirm == true) Navigator.pop(context);
      },
      child: Scaffold(
        backgroundColor: colors.surfaceContainerLow,
        appBar: AppBar(
          titleSpacing: 0,
          title: Text(spec.name, maxLines: 1, overflow: TextOverflow.ellipsis),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilledButton.icon(
                onPressed: busy.value ? null : propose,
                icon: const Icon(Icons.auto_awesome, size: 18),
                label: Text(s.ai),
              ),
            ),
          ],
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: Column(
                children: [
                  Expanded(
                    child: AbsorbPointer(
                      absorbing: busy.value,
                      child: ListView(
                        controller: scroll,
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: SegmentedButton<bool>(
                                  segments: [
                                    ButtonSegment(
                                      value: false,
                                      label: Text(s.diagram),
                                    ),
                                    ButtonSegment(
                                      value: true,
                                      label: Text(s.code),
                                    ),
                                  ],
                                  selected: {code.value},
                                  onSelectionChanged: (v) =>
                                      code.value = v.single,
                                ),
                              ),
                              IconButton(
                                tooltip: s.details,
                                onPressed: edit,
                                icon: const Icon(Icons.tune),
                              ),
                              if (original.value != null)
                                IconButton(
                                  tooltip: s.deleteDraft,
                                  onPressed: () => persist(delete: true),
                                  icon: const Icon(Icons.delete_outline),
                                ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Material(
                            color: colors.surfaceContainerLowest,
                            borderRadius: BorderRadius.circular(16),
                            clipBehavior: Clip.antiAlias,
                            child: ListTile(
                              leading: githubLogo(),
                              title: Text(repository.name),
                              subtitle: Text(spec.branch),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: edit,
                            ),
                          ),
                          if (code.value) ...[
                            const SizedBox(height: 12),
                            FlowCode(
                              repository: repository,
                              value: value.value,
                            ),
                          ] else ...[
                            for (final push in [false, true])
                              _TriggerSteps(
                                title: push ? s.push : s.pr,
                                steps: push ? spec.push : spec.pullRequest,
                                onChanged: (steps) => change(push, steps),
                              ),
                            if (spec.push.contains(FlowStep.ios) ||
                                spec.pullRequest.contains(FlowStep.ios))
                              Padding(
                                padding: const EdgeInsets.only(top: 12),
                                child: Text(s.mac),
                              ),
                            const SizedBox(height: 16),
                            Text(s.draftHint, style: theme.textTheme.bodySmall),
                          ],
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                    child: SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: busy.value || !dirty ? null : persist,
                        icon: busy.value
                            ? const SizedBox.square(
                                dimension: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : Icon(
                                dirty ? Icons.save_outlined : Icons.check,
                                size: 18,
                              ),
                        label: Text(dirty ? s.save : s.saved),
                      ),
                    ),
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

enum _Action { up, down, remove }

class _TriggerSteps extends StatelessWidget {
  const _TriggerSteps({
    required this.title,
    required this.steps,
    required this.onChanged,
  });

  final String title;
  final List<FlowStep> steps;
  final ValueChanged<List<FlowStep>> onChanged;

  Widget icon(BuildContext context, FlowStep step) => CircleAvatar(
    backgroundColor: Theme.of(context).colorScheme.secondaryContainer,
    child: Icon(switch (step) {
      FlowStep.format => Icons.format_align_left,
      FlowStep.analyze => Icons.code,
      FlowStep.test => Icons.science_outlined,
      FlowStep.apk => Icons.android,
      FlowStep.ios => Icons.phone_iphone,
      FlowStep.web => Icons.language,
    }),
  );

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final s = t.flowEditor;
    final theme = Theme.of(context);
    final available = FlowStep.values.where((step) => !steps.contains(step));

    Future<void> add() async {
      final next = await showModalBottomSheet<FlowStep>(
        context: context,
        showDragHandle: true,
        useSafeArea: true,
        isScrollControlled: true,
        constraints: const BoxConstraints(maxWidth: 600),
        builder: (sheet) => SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            shrinkWrap: true,
            children: [
              Text(s.addStep, style: theme.textTheme.titleLarge),
              const SizedBox(height: 12),
              for (final step in available)
                ListTile(
                  leading: icon(context, step),
                  title: Text(step.label(t)),
                  onTap: () => Navigator.pop(sheet, step),
                ),
            ],
          ),
        ),
      );
      if (context.mounted && next != null) onChanged([...steps, next]);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(child: Text(title, style: theme.textTheme.titleMedium)),
            if (available.isNotEmpty)
              IconButton.filledTonal(
                tooltip: '$title · ${s.addStep}',
                onPressed: add,
                icon: const Icon(Icons.add),
              ),
          ],
        ),
        const SizedBox(height: 4),
        if (steps.isEmpty)
          TextButton.icon(
            onPressed: add,
            icon: const Icon(Icons.add),
            label: Text(s.emptySteps),
          ),
        for (final (index, step) in steps.indexed) ...[
          if (index > 0)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Icon(Icons.south, color: theme.colorScheme.outline),
            ),
          Material(
            color: theme.colorScheme.surfaceContainerLowest,
            borderRadius: BorderRadius.circular(16),
            child: ListTile(
              minTileHeight: 68,
              leading: icon(context, step),
              title: Text(step.label(t)),
              trailing: PopupMenuButton<_Action>(
                tooltip: step.label(t),
                onSelected: (action) {
                  final result = [...steps]..removeAt(index);
                  switch (action) {
                    case _Action.up:
                      result.insert(index - 1, step);
                    case _Action.down:
                      result.insert(index + 1, step);
                    case _Action.remove:
                      break;
                  }
                  onChanged(result);
                },
                itemBuilder: (_) => [
                  if (index > 0)
                    PopupMenuItem(value: _Action.up, child: Text(s.up)),
                  if (index + 1 < steps.length)
                    PopupMenuItem(value: _Action.down, child: Text(s.down)),
                  PopupMenuItem(value: _Action.remove, child: Text(s.remove)),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}
