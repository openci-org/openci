import 'package:dashboard/app_locale_provider.dart';
import 'package:dashboard/app_strings.dart';
import 'package:dashboard/connections/local_development_connection.dart';
import 'package:dashboard/root.dart';
import 'package:dashboard/team/capture_github_connection_return.dart';
import 'package:dashboard/team/pending_github_connection_return_provider.dart';
import 'package:dashboard/utilities/crash_reporting.dart';
import 'package:dashboard/utilities/shared_preferences_provider.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> main() async {
  try {
    final pendingGitHubReturn = PendingGitHubConnectionReturn(
      kIsWeb ? captureGitHubConnectionReturn() : null,
    );
    WidgetsFlutterBinding.ensureInitialized();
    if (kIsWeb) {
      usePathUrlStrategy();
    }

    final localDevelopment = LocalDevelopmentConnection.fromEnvironment();

    final crashlytics = await initializeCrashReporting();
    final sharedPreferences = await SharedPreferences.getInstance();
    initializeLocale(sharedPreferences);

    final app = ProviderScope(
      observers: [
        CrashReportingObserver(crashlytics),
      ],
      overrides: [
        sharedPreferencesProvider.overrideWithValue(sharedPreferences),
        localDevelopmentConnectionProvider.overrideWithValue(localDevelopment),
        pendingGitHubConnectionReturnProvider.overrideWithValue(
          pendingGitHubReturn,
        ),
      ],
      child: TranslationProvider(child: const Root()),
    );

    runApp(app);
  } catch (e, s) {
    debugPrint('[OpenCI] CRITICAL INITIALIZATION ERROR: $e');
    debugPrintStack(stackTrace: s);
    runApp(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(24.0),
              child: SelectableText(
                'Initialization failed:\n$e\n\n$s',
                style: const TextStyle(
                  color: Colors.red,
                  fontFamily: 'monospace',
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
