import 'package:dashboard/app_strings.dart';
import 'package:dashboard/auth/auth_page.dart';
import 'package:dashboard/root/dashboard_root.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'test_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Dashboard signs in with email and password', (tester) async {
    await startDashboard(tester);
    const email = String.fromEnvironment('DASHBOARD_PATROL_EMAIL');
    const password = String.fromEnvironment('DASHBOARD_PATROL_PASSWORD');
    if (email.isEmpty || password.isEmpty) {
      fail('Set DASHBOARD_PATROL_EMAIL and DASHBOARD_PATROL_PASSWORD.');
    }

    final emailField = find.widgetWithText(TextFormField, t.auth.email);
    await tester.ensureVisible(emailField);
    await tester.enterText(emailField, email);
    final passwordField = find.widgetWithText(TextFormField, t.auth.password);
    await tester.ensureVisible(passwordField);
    await tester.enterText(passwordField, password);
    final login = find.widgetWithText(OutlinedButton, t.auth.login);
    await tester.ensureVisible(login);
    await tester.pump();
    expect(tester.widget<OutlinedButton>(login).onPressed, isNotNull);
    await tester.tap(login);

    await waitFor(tester, find.byType(DashboardRoot), seconds: 60);
    expect(find.byType(AuthPage), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
