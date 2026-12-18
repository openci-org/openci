import 'package:dashboard/app_strings.dart';
import 'package:dashboard/root.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'test_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Dashboard shows sign-in options on startup', (tester) async {
    await startDashboard(tester);
    expect(find.byType(Root), findsOneWidget);
    expect(find.text('OpenCI'), findsOneWidget);
    expect(find.byType(TextFormField), findsNWidgets(2));
    expect(find.widgetWithText(OutlinedButton, t.auth.login), findsOneWidget);
    final google = find.widgetWithText(FilledButton, t.auth.continueWithGoogle);
    await waitFor(
      tester,
      google,
      ready: () => tester.widget<FilledButton>(google).onPressed != null,
    );
    await tester.ensureVisible(google);
    await tester.pump();
    expect(google.hitTestable(), findsOneWidget);
    expect(tester.widget<FilledButton>(google).onPressed, isNotNull);
  });
}
