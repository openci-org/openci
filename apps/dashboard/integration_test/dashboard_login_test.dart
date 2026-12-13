import 'package:dashboard/app_strings.dart';
import 'package:dashboard/auth/auth_page.dart';
import 'package:dashboard/main.dart' as app;
import 'package:dashboard/root.dart';
import 'package:dashboard/root/dashboard_root.dart';
// Match the widget types imported by AuthPage until its Material migration.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/common.dart' show Failure;
import 'package:integration_test/integration_test.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  var stage = 'checking test configuration';
  // Release mode drops FlutterErrorDetails text. Report only the stage and
  // failure type so AndroidJUnitRunner diagnostics never include credentials.
  final report = reportTestException;
  reportTestException = (details, name) {
    report(details, name);
    if (binding.results[name] is Failure) {
      binding.results[name] = Failure(
        name,
        'Failed while $stage (${details.exception.runtimeType})',
      );
    }
  };
  testWidgets('Dashboard signs in with email and password', (tester) async {
    const email = String.fromEnvironment('DASHBOARD_PATROL_EMAIL');
    const password = String.fromEnvironment('DASHBOARD_PATROL_PASSWORD');
    if (email.isEmpty || password.isEmpty) {
      fail('Missing Dashboard test account.');
    }

    Future<void> waitFor(String target, bool Function() ready) async {
      stage = 'waiting for $target';
      final timer = Stopwatch()..start();
      while (!ready()) {
        if (timer.elapsed > const Duration(seconds: 60)) {
          fail('Timed out waiting for $target');
        }
        await tester.pump(const Duration(milliseconds: 150));
        expect(tester.takeException(), isNull);
      }
      stage = 'checking $target';
    }

    // Release builds reject text events sent with the debug-only client ID -1.
    // Register the test keyboard before any field opens its input connection.
    tester.testTextInput.register();
    addTearDown(tester.testTextInput.unregister);

    stage = 'starting Dashboard';
    await app.main();
    await waitFor(
      'login page',
      () => find.byType(AuthPage).evaluate().isNotEmpty,
    );
    expect(find.byType(Root), findsOneWidget);
    expect(find.text('OpenCI'), findsOneWidget);
    expect(find.byType(TextFormField), findsNWidgets(2));
    final google = find.widgetWithText(FilledButton, t.auth.continueWithGoogle);
    await waitFor(
      'login enabled',
      () =>
          google.evaluate().isNotEmpty &&
          tester.widget<FilledButton>(google).onPressed != null,
    );

    final emailField = find.widgetWithText(TextFormField, t.auth.email);
    final passwordField = find.widgetWithText(TextFormField, t.auth.password);
    final login = find.widgetWithText(OutlinedButton, t.auth.login);
    await tester.ensureVisible(login);
    await tester.pumpAndSettle();
    // Keep both credentials out of the recording. IgnorePointer leaves the
    // actual form fields and submit button interactive.
    final fields = tester
        .getRect(emailField)
        .expandToInclude(tester.getRect(passwordField));
    final mask = OverlayEntry(
      builder: (_) => Positioned.fromRect(
        rect: fields.inflate(2),
        child: const IgnorePointer(
          child: ColoredBox(
            color: Color(0xffeceff4),
            child: Center(child: Icon(Icons.lock_outline)),
          ),
        ),
      ),
    );
    Overlay.of(tester.element(emailField), rootOverlay: true).insert(mask);
    await tester.pump();
    try {
      stage = 'entering credentials';
      await tester.enterText(emailField, email);
      await tester.pump();
      await tester.enterText(passwordField, password);
      await tester.pump();
      // Compare booleans so failing assertions never print either credential.
      expect(
        tester.widget<TextFormField>(emailField).controller!.text == email,
        isTrue,
      );
      expect(
        tester.widget<TextFormField>(passwordField).controller!.text ==
            password,
        isTrue,
      );
      await waitFor(
        'submit enabled',
        () => tester.widget<OutlinedButton>(login).onPressed != null,
      );
      stage = 'submitting the form';
      expect(login.hitTestable(), findsOneWidget);
      await tester.tap(login);
      await waitFor('Firebase sign-in', () {
        if (find.byType(AuthPage).evaluate().isEmpty) return true;
        for (final error in {
          'network error': t.common.networkFailed,
          'invalid credentials': t.auth.invalidCredentials,
          'rate limited': t.settings.emailVerificationRateLimited,
          'account disabled': t.auth.accountDisabled,
          'authentication error': t.auth.operationFailed,
        }.entries) {
          if (find.text(error.value).evaluate().isNotEmpty) {
            stage = 'signing in (${error.key})';
            fail('Sign-in failed');
          }
        }
        return false;
      });
      await waitFor(
        'team dashboard',
        () =>
            find.byType(DashboardRoot).evaluate().isNotEmpty &&
            find.byType(AuthPage, skipOffstage: false).evaluate().isEmpty,
      );
      expect(find.byType(DashboardRoot), findsOneWidget);
      expect(find.byType(AuthPage), findsNothing);
    } finally {
      mask.remove();
      mask.dispose();
    }
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.takeException(), isNull);
  });
}
