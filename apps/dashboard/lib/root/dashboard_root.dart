import 'package:dashboard/app_strings.dart';
import 'package:dashboard/auth/auth_page.dart';
import 'package:dashboard/auth/auth_provider.dart';
import 'package:dashboard/cicd_log/cicd_logs_page.dart';
import 'package:dashboard/extensions/async_value_extensions.dart';
import 'package:dashboard/extensions/circular_progress_indicator_extensions.dart';
import 'package:dashboard/firebase/firebase_config_provider.dart';
import 'package:dashboard/secret_manager/secret_manager_page.dart';
import 'package:dashboard/settings/settings_page.dart';
import 'package:dashboard/team/selected_team_provider.dart';
import 'package:dashboard/team/switch_team_bottom_sheet.dart';
import 'package:dashboard/team/team_provider.dart';
import 'package:dashboard/utilities/async_error_widget.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

class DashboardRouteGateway extends ConsumerWidget {
  const DashboardRouteGateway({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authState = ref.watch(authStateChangesProvider);

    return authState.when(
      loading: () =>
          const CircularProgressIndicator.adaptive().withScaffoldCenter(),
      error: asyncErrorWidget,
      data: (user) {
        if (user == null) {
          return const AuthPage();
        }

        final configAsync = ref.watch(selfHostedConfigProvider);
        final selectedTeamIdAsync = ref.watch(selectedTeamIdProvider);
        final teamAsync = ref.watch(selectedTeamProvider);

        return (configAsync, selectedTeamIdAsync, teamAsync).when(
          loading: () =>
              const CircularProgressIndicator.adaptive().withScaffoldCenter(),
          error: asyncErrorWidget,
          data: (_, selectedTeamId, _) {
            if (selectedTeamId == null) {
              ref.read(firebaseAuthProvider).requireValue.signOut();
              throw Exception("No team selected");
            }

            return DashboardRoot(
              key: ValueKey(selectedTeamId),
              teamId: selectedTeamId,
              onSwitchTeam: () => showTeamFlowModal(context),
            );
          },
        );
      },
    );
  }
}

class DashboardRoot extends HookWidget {
  const DashboardRoot({
    required this.teamId,
    super.key,
    this.onSwitchTeam,
  });

  final String teamId;
  final VoidCallback? onSwitchTeam;

  @override
  Widget build(BuildContext context) {
    final selectedIndex = useState(0);
    return Scaffold(
      bottomNavigationBar: NavigationBar(
        selectedIndex: selectedIndex.value,
        onDestinationSelected: (index) {
          selectedIndex.value = index;
        },
        destinations: [
          NavigationDestination(
            icon: Icon(Icons.history_outlined),
            selectedIcon: Icon(Icons.history_rounded),
            label: context.t.logs.title,
          ),
          NavigationDestination(
            icon: Icon(Icons.key_outlined),
            selectedIcon: Icon(Icons.key_rounded),
            label: context.t.secrets.title,
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings_rounded),
            label: context.t.settings.title,
          ),
        ],
      ),
      body: SafeArea(
        child: IndexedStack(
          index: selectedIndex.value,
          children: [
            CicdLogsPage(teamId: teamId),
            const SecretManagerPage(),
            SettingsPage(onSwitchTeam: onSwitchTeam),
          ],
        ),
      ),
    );
  }
}
