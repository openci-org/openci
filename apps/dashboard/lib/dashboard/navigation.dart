import 'package:dashboard/app_strings.dart';
import 'package:material_ui/material_ui.dart';

enum DashboardTab { flows, runs, connections, settings }

class DashboardNavigation extends StatelessWidget {
  const DashboardNavigation({
    super.key,
    required this.tab,
    required this.onChanged,
    required this.child,
  });

  final DashboardTab tab;
  final ValueChanged<DashboardTab> onChanged;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final destinations = [
      (Icons.account_tree_outlined, t.settings.flows),
      (Icons.history, t.logs.history),
      (Icons.key, t.settings.connections),
      (Icons.settings_outlined, t.settings.title),
    ];
    final size = MediaQuery.sizeOf(context);
    final wide = size.width >= 840 && size.height >= 480;
    final extended = size.width >= 1120;
    final theme = Theme.of(context);

    void select(int index) => onChanged(DashboardTab.values[index]);

    return Scaffold(
      body: Row(
        children: [
          if (wide)
            NavigationRail(
              extended: extended,
              leading: extended
                  ? Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: Text(
                        'GenuineCI',
                        style: theme.textTheme.titleLarge?.copyWith(
                          color: theme.colorScheme.primary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    )
                  : null,
              labelType: extended
                  ? NavigationRailLabelType.none
                  : NavigationRailLabelType.all,
              minWidth: extended ? 72 : 112,
              selectedLabelTextStyle: extended
                  ? theme.textTheme.titleSmall?.copyWith(
                      color: theme.colorScheme.primary,
                    )
                  : null,
              unselectedLabelTextStyle: extended
                  ? theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    )
                  : null,
              minExtendedWidth: 220,
              scrollable: true,
              selectedIndex: tab.index,
              onDestinationSelected: select,
              destinations: [
                for (final (icon, label) in destinations)
                  NavigationRailDestination(
                    icon: Icon(icon),
                    label: Text(label),
                  ),
              ],
            ),
          Expanded(child: child),
        ],
      ),
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              selectedIndex: tab.index,
              onDestinationSelected: select,
              destinations: [
                for (final (icon, label) in destinations)
                  NavigationDestination(icon: Icon(icon), label: label),
              ],
            ),
    );
  }
}
