import 'package:dashboard/app_strings.dart';
import 'package:dashboard/team/supabase_team_card.dart';
import 'package:material_ui/material_ui.dart';

Widget githubLogo([double size = 24]) => Image.asset(
  'assets/github.png',
  width: size,
  height: size,
  excludeFromSemantics: true,
);

class GitHubLayout extends StatelessWidget {
  const GitHubLayout({
    super.key,
    required this.back,
    required this.children,
    this.actions = const [],
    this.title,
    this.step,
    this.onFirstStep,
    this.center = false,
  });
  final VoidCallback? back;
  final String? title;
  final int? step;
  final VoidCallback? onFirstStep;
  final List<Widget> children;
  final List<Widget> actions;
  final bool center;

  Future<void> _steps(BuildContext context) async {
    final t = context.t.githubApp;
    final colors = Theme.of(context).colorScheme;
    final labels = [t.connect, t.choose, t.flow, t.test];
    const icons = [
      Icons.link,
      Icons.folder_outlined,
      Icons.account_tree_outlined,
      Icons.play_arrow,
    ];
    final first = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: colors.surfaceContainerLow,
      showDragHandle: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(t.setup, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 16),
              for (var i = 0; i < 4; i++)
                ListTile(
                  leading: Icon(icons[i]),
                  title: Text(labels[i]),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                  minTileHeight: 56,
                  shape: const StadiumBorder(),
                  tileColor: i + 1 == step ? colors.secondaryContainer : null,
                  enabled: i < step!,
                  trailing: i + 1 < step! ? const Icon(Icons.check) : null,
                  onTap: () => Navigator.pop(context, i + 1 < step!),
                ),
            ],
          ),
        ),
      ),
    );
    if (first == true && context.mounted) onFirstStep?.call();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final leading = SizedBox.square(
      dimension: 48,
      child: IconButton(
        tooltip: MaterialLocalizations.of(context).backButtonTooltip,
        onPressed: back,
        icon: const Icon(Icons.arrow_back),
      ),
    );
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: Column(
              children: [
                if (step != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(0, 8, 8, 8),
                    child: Row(
                      children: [
                        leading,
                        const SizedBox(width: 10),
                        Expanded(
                          child: LinearProgressIndicator(
                            value: step! / 4,
                            borderRadius: BorderRadius.circular(2),
                            backgroundColor: colors.primaryContainer,
                            stopIndicatorRadius: 0,
                            trackGap: 0,
                          ),
                        ),
                        const SizedBox(width: 10),
                        TextButton(
                          style: TextButton.styleFrom(
                            minimumSize: const Size(82, 40),
                          ),
                          onPressed: () => _steps(context),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text('$step / 4'),
                              const SizedBox(width: 8),
                              const Icon(Icons.expand_more, size: 18),
                            ],
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 16, 8),
                    child: Row(
                      children: [
                        leading,
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            title ?? context.t.githubApp.title,
                            style: theme.textTheme.titleLarge,
                          ),
                        ),
                      ],
                    ),
                  ),
                Expanded(
                  child: CustomScrollView(
                    slivers: [
                      if (!center)
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
                          sliver: SliverList.list(children: children),
                        ),
                      SliverLayoutBuilder(
                        builder: (context, constraints) => SliverToBoxAdapter(
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              minHeight:
                                  (constraints.viewportMainAxisExtent -
                                          constraints.precedingScrollExtent)
                                      .clamp(0, double.infinity),
                            ),
                            child: Padding(
                              padding: EdgeInsets.fromLTRB(
                                20,
                                16,
                                20,
                                step != null || center ? 16 : 24,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                mainAxisAlignment: center
                                    ? MainAxisAlignment.spaceBetween
                                    : MainAxisAlignment.end,
                                children: [
                                  if (center) ...[
                                    const SizedBox.shrink(),
                                    Column(children: children),
                                  ],
                                  Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: actions,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class GitHubTile extends StatelessWidget {
  const GitHubTile(
    this.icon,
    this.title,
    this.description, {
    super.key,
    this.onTap,
    this.trailing,
    this.avatar = false,
    this.selected,
    this.logo = false,
  });
  final IconData icon;
  final String title;
  final String description;
  final VoidCallback? onTap;
  final Widget? trailing;
  final bool avatar;
  final bool? selected;
  final bool logo;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final checked = selected == true;
    final choosing = selected != null;
    final tile = ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      minVerticalPadding: ListTileTheme.of(context).minVerticalPadding ?? 14,
      horizontalTitleGap: 16,
      minLeadingWidth: 24,
      leading: logo
          ? githubLogo()
          : avatar
          ? CircleAvatar(
              backgroundColor: colors.secondaryContainer,
              foregroundColor: colors.onSurfaceVariant,
              child: Icon(icon),
            )
          : Icon(icon, color: colors.primary),
      title: Text(
        title,
        style: logo || avatar
            ? Theme.of(context).textTheme.titleMedium
            : Theme.of(context).textTheme.bodyLarge,
      ),
      subtitle: Text(
        description,
        style: Theme.of(
          context,
        ).textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
      ),
      trailing: choosing
          ? Icon(
              checked
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
              color: checked ? colors.primary : colors.onSurfaceVariant,
            )
          : trailing ??
                (onTap == null
                    ? null
                    : SizedBox(
                        width: avatar ? 40 : 24,
                        child: const Icon(Icons.chevron_right),
                      )),
      onTap: onTap,
    );
    if (!choosing) return tile;
    return Semantics(
      checked: checked,
      inMutuallyExclusiveGroup: true,
      child: Material(
        color: checked ? colors.secondaryContainer : colors.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: checked ? BorderSide(color: colors.primary) : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: tile,
      ),
    );
  }
}

class GitHubCard extends StatelessWidget {
  const GitHubCard(this.children, {super.key, this.dividers = true});
  final List<Widget> children;
  final bool dividers;
  @override
  Widget build(BuildContext context) => SupabaseTeamCard(
    child: Column(
      children: [
        for (final (i, child) in children.indexed) ...[
          if (i > 0 && dividers) const Divider(height: 1),
          child,
        ],
      ],
    ),
  );
}

class GitHubNotice extends StatelessWidget {
  const GitHubNotice(this.title, this.body, {super.key});
  final String title;
  final String body;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Material(
      color: colors.primaryContainer,
      borderRadius: BorderRadius.circular(16),
      child: ListTile(
        minTileHeight: 80,
        horizontalTitleGap: 12,
        textColor: colors.onPrimaryContainer,
        leading: CircleAvatar(
          backgroundColor: colors.primary,
          foregroundColor: colors.onPrimary,
          child: const Icon(Icons.check_circle_outline, size: 22),
        ),
        title: Text(
          title,
          style: theme.textTheme.titleMedium?.copyWith(
            color: colors.onPrimaryContainer,
          ),
        ),
        subtitle: Text(body),
      ),
    );
  }
}
