import 'package:dashboard/app_locale_provider.dart';
import 'package:dashboard/app_strings.dart';
import 'package:dashboard/auth/email_otp_page.dart';
import 'package:dashboard/connections/local_development_connection.dart';
import 'package:dashboard/root.dart';
import 'package:dashboard/team/capture_github_connection_return.dart';
import 'package:dashboard/team/pending_github_connection_return_provider.dart';
import 'package:dashboard/utilities/sentry_provider_observer.dart';
import 'package:dashboard/utilities/shared_preferences_provider.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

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
    const url = String.fromEnvironment('SUPABASE_URL');
    const key = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');
    Supabase? supabase;
    if (url.isNotEmpty || key.isNotEmpty) {
      final uri = Uri.tryParse(url);
      const localHosts = {'localhost', '127.0.0.1', '::1', '10.0.2.2'};
      final localHttp = uri?.scheme == 'http' && localHosts.contains(uri?.host);
      if (uri == null ||
          uri.host.isEmpty ||
          (uri.scheme != 'https' && !localHttp) ||
          !key.startsWith('sb_publishable_')) {
        throw StateError('Check SUPABASE_URL and SUPABASE_PUBLISHABLE_KEY.');
      }
      supabase = await Supabase.initialize(
        url: url,
        publishableKey: key,
        authOptions: FlutterAuthClientOptions(
          detectSessionInUri: false,
          localStorage: SharedPreferencesLocalStorage(
            persistSessionKey: 'genuineci.auth.$url',
          ),
        ),
      );
    }

    final sharedPreferences = await SharedPreferences.getInstance();
    initializeLocale(sharedPreferences);

    final app = ProviderScope(
      observers: [
        SentryProviderObserver(),
      ],
      overrides: [
        sharedPreferencesProvider.overrideWithValue(sharedPreferences),
        localDevelopmentConnectionProvider.overrideWithValue(localDevelopment),
        pendingGitHubConnectionReturnProvider.overrideWithValue(
          pendingGitHubReturn,
        ),
      ],
      child: TranslationProvider(
        child: supabase == null
            ? const Root()
            : MaterialApp(
                debugShowCheckedModeBanner: false,
                supportedLocales: AppLocaleUtils.supportedLocales,
                localizationsDelegates: GlobalMaterialLocalizations.delegates,
                home: EmailOtpPage(auth: supabase.client.auth),
              ),
      ),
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
        options.attachScreenshot = true;
        options.privacy.maskAllText = supabase != null;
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
