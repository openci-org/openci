import 'package:dashboard/app_strings.dart';
import 'package:dashboard/auth/auth_page.dart';
import 'package:dashboard/main.dart' as app;
// AuthPage still uses the Flutter SDK's Material widget types.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Dashboard shows the sign-in screen', (tester) async {
    await app.main();

    // The loading indicator keeps scheduling frames while Firebase initializes.
    final page = find.byType(AuthPage);
    final elapsed = Stopwatch()..start();
    while (page.evaluate().isEmpty) {
      if (elapsed.elapsed > const Duration(seconds: 30)) {
        fail('Dashboard did not reach the sign-in screen');
      }
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
    }

    expect(find.text('OpenCI').hitTestable(), findsOneWidget);
    expect(find.widgetWithText(TextFormField, t.auth.email), findsOneWidget);
    expect(find.widgetWithText(TextFormField, t.auth.password), findsOneWidget);
    final login = find.widgetWithText(OutlinedButton, t.auth.login);
    await tester.ensureVisible(login);
    await tester.pumpAndSettle();
    expect(login.hitTestable(), findsOneWidget);
    expect(tester.widget<OutlinedButton>(login).onPressed, isNotNull);
    expect(tester.takeException(), isNull);
  });
}
