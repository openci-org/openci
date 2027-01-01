import 'package:dashboard/app_strings.dart';
import 'package:material_ui/material_ui.dart';

class SecretLayout extends StatelessWidget {
  const SecretLayout({
    super.key,
    required this.title,
    required this.teamName,
    this.children = const [],
    required this.actions,
    this.modal = false,
    this.busy = false,
    this.center,
    this.list,
  });

  final String title;
  final String teamName;
  final List<Widget> children;
  final List<Widget> actions;
  final bool modal;
  final bool busy;
  final Widget? center;
  final Widget? list;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final listing = list != null;
    final team = Padding(
      padding: listing
          ? const EdgeInsets.fromLTRB(16, 0, 24, 8)
          : EdgeInsets.fromLTRB(20, 12, 20, modal ? 16 : 24),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: listing ? 48 : 28),
        child: Row(
          children: [
            Icon(Icons.groups_outlined, color: colors.primary, size: 22),
            SizedBox(width: listing ? 12 : 10),
            Expanded(
              child: Text(
                teamName,
                style: theme.textTheme.titleMedium,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
    final footer = Padding(
      padding: EdgeInsets.fromLTRB(20, listing ? 8 : 16, 20, modal ? 12 : 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: actions,
      ),
    );

    return PopScope(
      canPop: !busy,
      child: Scaffold(
        backgroundColor: colors.surfaceContainerLowest,
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 16, 8),
                    child: Row(
                      children: [
                        SizedBox.square(
                          dimension: 48,
                          child: IconButton(
                            tooltip: modal
                                ? context.t.common.close
                                : MaterialLocalizations.of(
                                    context,
                                  ).backButtonTooltip,
                            onPressed: busy
                                ? null
                                : () => Navigator.pop(context),
                            icon: Icon(modal ? Icons.close : Icons.arrow_back),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(title, style: theme.textTheme.titleLarge),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        // Keep the team and Add action visible for long lists.
                        // Forms and short windows scroll as a unit with the keyboard.
                        final pinned = listing && constraints.maxHeight >= 280;
                        final scroll = CustomScrollView(
                          slivers: [
                            if (!pinned) SliverToBoxAdapter(child: team),
                            if (children.isNotEmpty)
                              SliverPadding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 20,
                                ),
                                sliver: SliverList.list(children: children),
                              ),
                            ?list,
                            if (center != null || !pinned)
                              SliverFillRemaining(
                                hasScrollBody: false,
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    if (center != null)
                                      Expanded(child: Center(child: center))
                                    else
                                      const Spacer(),
                                    if (!pinned) footer,
                                  ],
                                ),
                              ),
                          ],
                        );
                        if (!pinned) return scroll;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            team,
                            Expanded(child: scroll),
                            footer,
                          ],
                        );
                      },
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
