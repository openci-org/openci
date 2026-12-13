import 'dart:io';

import 'package:dashboard/app_strings.dart';
import 'package:dashboard/auth/account_setup_provider.dart';
import 'package:dashboard/auth/auth_page.dart';
import 'package:dashboard/auth/auth_provider.dart';
import 'package:dashboard/main.dart' as app;
import 'package:dashboard/root.dart';
import 'package:dashboard/root/dashboard_root.dart';
import 'package:dashboard/team/team_provider.dart';
// Match the widget types imported by AuthPage until its Material migration.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/common.dart' show Failure;
import 'package:integration_test/integration_test.dart';

// Data Connect uses Dart's TLS stack, while Firebase Auth uses Android's.
// If Dart cannot see the system roots in DroidSim, use the Linux runner's
// trusted CA bundle. Both connections require a valid certificate and host.
Future<void> _checkDataConnectTls() async {
  const asset = String.fromEnvironment('DROIDSIM_CA_ASSET');
  if (asset.isEmpty) return;

  Future<void> connect() async {
    final socket = await SecureSocket.connect(
      'firebasedataconnect.googleapis.com',
      443,
      timeout: const Duration(seconds: 12),
    );
    socket.destroy();
  }

  try {
    await connect();
  } on HandshakeException catch (e) {
    if (!e.toString().contains('CERTIFICATE_VERIFY_FAILED')) rethrow;
    final bundle = await rootBundle.load(asset);
    SecurityContext.defaultContext.setTrustedCertificatesBytes(
      bundle.buffer.asUint8List(bundle.offsetInBytes, bundle.lengthInBytes),
    );
    await connect();
    stderr.writeln('DroidSim: verified Data Connect TLS with runner CA bundle');
  }
}

String _errorCategory(Object error) {
  final text = error.toString();
  for (final category in const [
    'CERTIFICATE_VERIFY_FAILED',
    'HandshakeException',
    'Failed host lookup',
    'SocketException',
    'Permission denied',
    'Connection refused',
    'unauthorized',
    'PERMISSION_DENIED',
    'TimeoutException',
    'UNAUTHENTICATED',
    'No teams available',
  ]) {
    if (text.contains(category)) return category;
  }
  final status = RegExp(r'status code of (\d{3})').firstMatch(text);
  if (status != null) return 'HTTP ${status[1]}';
  return error.runtimeType.toString();
}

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

    stage = 'checking Data Connect TLS';
    try {
      await _checkDataConnectTls();
    } catch (error) {
      stage = 'checking Data Connect TLS (${_errorCategory(error)})';
      rethrow;
    }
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
      final providers = ProviderScope.containerOf(
        tester.element(emailField),
        listen: false,
      );
      await tester.tap(login);
      await waitFor('Firebase sign-in', () {
        final auth = providers.read(authStateChangesProvider);
        if (auth.hasError) {
          stage = 'checking Firebase session (${_errorCategory(auth.error!)})';
          fail('Firebase session failed');
        }
        if (auth.asData?.value != null) return true;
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
      await waitFor('team dashboard', () {
        if (!providers.read(accountSetupProvider.exists)) return false;
        final setup = providers.read(accountSetupProvider);
        if (setup.hasError) {
          stage = 'loading account (${_errorCategory(setup.error!)})';
          fail('Account setup failed');
        }
        if (providers.read(teamListProvider.exists)) {
          final teams = providers.read(teamListProvider);
          if (teams.hasError) {
            stage = 'loading teams (${_errorCategory(teams.error!)})';
            fail('Team list failed');
          }
        }
        return find.byType(DashboardRoot).evaluate().isNotEmpty &&
            find.byType(AuthPage, skipOffstage: false).evaluate().isEmpty;
      });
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
