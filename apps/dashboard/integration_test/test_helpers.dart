import 'package:dashboard/auth/auth_page.dart';
import 'package:dashboard/auth/email_otp_page.dart';
import 'package:dashboard/main.dart' as app;
import 'package:flutter_test/flutter_test.dart';
import 'package:openci_integration_test/openci_integration_test.dart';

const useOtp = String.fromEnvironment('SUPABASE_URL') != '';

Future<void> startDashboard(WidgetTester tester) async {
  // Register before any field opens an input connection.
  tester.testTextInput.register();
  addTearDown(tester.testTextInput.unregister);
  await openciIntegrationTest.initialized();
  await app.main();
  await waitFor(tester, find.byType(useOtp ? EmailOtpPage : AuthPage));
}

Future<void> waitFor(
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
