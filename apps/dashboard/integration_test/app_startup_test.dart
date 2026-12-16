import 'dart:io';

import 'package:dashboard/app_strings.dart';
import 'package:dashboard/auth/auth_page.dart';
import 'package:dashboard/main.dart' as app;
import 'package:dashboard/root.dart';
import 'package:dashboard/root/dashboard_root.dart';
import 'package:flutter/foundation.dart' show debugPrintSynchronously;
// Match the Flutter Material widget types used in AuthPage.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

// Dart's Android root store can be unavailable in Apksim. Use the trusted
// Linux roots for this test's HTTP clients, keeping normal TLS verification.
class _ApksimHttpOverrides extends HttpOverrides {
  _ApksimHttpOverrides(this.roots);

  final SecurityContext roots;

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context ?? roots);
}

Future<void> _useRunnerRoots() async {
  const asset = String.fromEnvironment('APKSIM_CA_ASSET');
  if (asset.isEmpty) return;
  final bundle = await rootBundle.load(asset);
  final roots = SecurityContext()
    ..setTrustedCertificatesBytes(
      bundle.buffer.asUint8List(bundle.offsetInBytes, bundle.lengthInBytes),
    );
  final previous = HttpOverrides.current;
  HttpOverrides.global = _ApksimHttpOverrides(roots);
  addTearDown(() => HttpOverrides.global = previous);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Dashboard signs in with email and password', (tester) async {
    // Register before any field opens an input connection.
    tester.testTextInput.register();
    addTearDown(tester.testTextInput.unregister);
    await _useRunnerRoots();
    await app.main();
    await _waitFor(tester, find.byType(AuthPage));
    expect(find.byType(Root), findsOneWidget);
    expect(find.text('OpenCI'), findsOneWidget);
    expect(find.byType(TextFormField), findsNWidgets(2));
    final google = find.widgetWithText(FilledButton, t.auth.continueWithGoogle);
    await _waitFor(
      tester,
      google,
      ready: () => tester.widget<FilledButton>(google).onPressed != null,
    );
    await tester.ensureVisible(google);
    await tester.pump();
    expect(google.hitTestable(), findsOneWidget);
    expect(tester.widget<FilledButton>(google).onPressed, isNotNull);
    debugPrintSynchronously('E2E: sign-in screen ready');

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

    await _waitFor(tester, find.byType(DashboardRoot), seconds: 60);
    expect(find.byType(AuthPage), findsNothing);
    expect(tester.takeException(), isNull);
    debugPrintSynchronously('E2E: dashboard visible');
  });
}

Future<void> _waitFor(
  WidgetTester tester,
  Finder finder, {
  int seconds = 30,
  bool Function()? ready,
}) async {
  final timer = Stopwatch()..start();
  while (finder.evaluate().isEmpty || !(ready?.call() ?? true)) {
    if (timer.elapsed > Duration(seconds: seconds)) {
      fail('Timed out waiting for $finder');
    }
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
  }
}
