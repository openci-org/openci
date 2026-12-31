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
    final inset = list == null ? 20.0 : 16.0;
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
                    padding: const EdgeInsets.all(8),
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
                    child: CustomScrollView(
                      slivers: [
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(inset, 12, inset, 0),
                          sliver: SliverList.list(
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    Icons.groups_outlined,
                                    color: colors.primary,
                                    size: 22,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      teamName,
                                      style: theme.textTheme.titleMedium
                                          ?.copyWith(height: 1.75),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                              SizedBox(height: modal || list != null ? 16 : 24),
                              ...children,
                            ],
                          ),
                        ),
                        ?list,
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (center != null)
                                Expanded(child: Center(child: center))
                              else
                                const Spacer(),
                              Padding(
                                padding: EdgeInsets.fromLTRB(
                                  20,
                                  16,
                                  20,
                                  modal ? 12 : 24,
                                ),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: actions,
                                ),
                              ),
                            ],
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
      ),
    );
  }
}
