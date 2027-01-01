import 'package:dashboard/app_strings.dart';
import 'package:dashboard/root.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'test_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Dashboard shows email OTP on startup', (tester) async {
    await startDashboard(tester);
    expect(find.byType(Root), findsOneWidget);
    expect(find.text('GenuineCI'), findsOneWidget);
    final send = find.widgetWithText(
      FilledButton,
      t.settings.sendVerificationEmail,
    );
    expect(tester.widget<FilledButton>(send).onPressed, isNull);
    final terms = find.byType(Checkbox);
    if (tester.widget<Checkbox>(terms).value != true) {
      await tester.ensureVisible(terms);
      await tester.tap(terms);
    }
    await tester.enterText(find.byType(TextField), 'tester@example.test');
    await tester.pumpAndSettle();
    await tester.ensureVisible(send);
    await tester.pump();
    expect(send.hitTestable(), findsOneWidget);
    expect(tester.widget<FilledButton>(send).onPressed, isNotNull);
  });
}
