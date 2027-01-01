import 'package:dashboard/app_locale_provider.dart';
import 'package:dashboard/app_strings.dart';
import 'package:dashboard/root.dart';
import 'package:dashboard/supabase/supabase_init.dart';
import 'package:dashboard/utilities/sentry_provider_observer.dart';
import 'package:dashboard/utilities/shared_preferences_provider.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> main() async {
  try {
    WidgetsFlutterBinding.ensureInitialized();
    if (kIsWeb) {
      usePathUrlStrategy();
    }

    final supabase = await initializeSupabase();

    final sharedPreferences = await SharedPreferences.getInstance();
    initializeLocale(sharedPreferences);

    final app = ProviderScope(
      observers: [
        SentryProviderObserver(),
      ],
      overrides: [
        sharedPreferencesProvider.overrideWithValue(sharedPreferences),
      ],
      child: TranslationProvider(child: Root(supabase: supabase)),
    );

    if (kDebugMode) {
      runApp(app);
      return;
    }

    await SentryFlutter.init(
      (options) {
        options.dsn = const String.fromEnvironment('SENTRY_DSN');
        options.sendDefaultPii = true;
        options.enableLogs = true;
        options.tracesSampleRate = 1.0;
        // ignore: experimental_member_use
        options.profilesSampleRate = 1.0;
        options.replay.sessionSampleRate = 1.0;
        options.replay.onErrorSampleRate = 1.0;
        options.attachScreenshot = false;
        options.privacy.maskAllText = true;
        options.privacy.maskAllImages = false;
      },
      appRunner: () => runApp(
        SentryWidget(
          child: app,
        ),
      ),
    );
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
