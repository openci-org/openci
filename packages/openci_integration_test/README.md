# OpenCI Integration Test

Use the Linux runner's trusted CA certificates in Flutter integration tests on apksim.
Add `openci_integration_test` to your app's dev dependencies alongside
`flutter_test` and `integration_test`. Call the helper inside the test before starting the app.

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:my_app/main.dart' as app;
import 'package:openci_integration_test/openci_integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('shows the sign-in screen', (tester) async {
    await openciIntegrationTest.initialized();
    app.main();
    await tester.pumpAndSettle();
    expect(find.text('Sign in'), findsOneWidget);
  });
}
```

## HTTPS on apksim

Dart may not find Android's trusted roots in apksim. The OpenCI workflow SDK
bundles the Linux runner's CA certificates by default in
`ci.runIntegrationTest()` starting with version 0.23.1. This requires a
`flutter.assets` list in your app's pubspec.

When the `APKSIM_CA_ASSET` Dart define is present, setup loads that asset for the current test. Dart HTTP clients that omit a security context use these roots for
certificate verification. Explicit security contexts are preserved. Without the
define, the package leaves HTTP settings unchanged. Test teardown restores
the previous settings.
