import 'package:material_ui/material_ui.dart';

class SupabaseTeamCard extends StatelessWidget {
  const SupabaseTeamCard({
    super.key,
    required this.child,
    this.first = true,
    this.last = true,
  });

  final Widget child;
  final bool first;
  final bool last;

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surfaceContainerLow,
    borderRadius: BorderRadius.vertical(
      top: first ? const Radius.circular(16) : Radius.zero,
      bottom: last ? const Radius.circular(16) : Radius.zero,
    ),
    clipBehavior: Clip.antiAlias,
    child: child,
  );
}
