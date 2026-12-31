import 'package:dashboard/app_strings.dart';
import 'package:dashboard/auth/account_setup_provider.dart';
import 'package:dashboard/auth/auth_provider.dart';
import 'package:dashboard/auth/email_otp_page.dart';
import 'package:dashboard/build_logs/supabase_builds_page.dart';
import 'package:dashboard/connections/active_connection_profile_provider.dart';
import 'package:dashboard/connections/connection_firebase_auth.dart';
import 'package:dashboard/deep_link/deep_link_listener.dart';
import 'package:dashboard/router/router.dart';
import 'package:dashboard/team/supabase_teams_page.dart';
import 'package:dashboard/utilities/async_error_widget.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/validation.dart';

class Root extends ConsumerWidget {
  const Root({super.key, this.supabase, this.initialUri});

  final SupabaseClient? supabase;
  final Uri? initialUri;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final locale = TranslationProvider.of(context).flutterLocale;
    if (supabase case final client?) {
      return StreamBuilder<AuthState>(
        key: ObjectKey(client),
        stream: client.auth.onAuthStateChange,
        builder: (context, state) {
          final session = state.data?.session ?? client.auth.currentSession;
          final user = session == null || session.isExpired
              ? null
              : session.user;
          final home = user == null
              ? EmailOtpPage(auth: client.auth)
              : SupabaseTeamsPage(client: client, user: user);
          final uri = initialUri ?? (kIsWeb ? Uri.base : null);
          final id = uri?.queryParametersAll['build']?.singleOrNull;
          final linked =
              id != null && UuidValidation.isValidUUID(fromString: id);
          return MaterialApp(
            // Discard the editor and its navigation history on account changes.
            key: ValueKey(user?.id),
            debugShowCheckedModeBanner: false,
            locale: locale,
            supportedLocales: AppLocaleUtils.supportedLocales,
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            routes: {'/': (_) => home},
            initialRoute: '/',
            // Preserve the GitHub target through OTP and on browser reload.
            onGenerateInitialRoutes: !linked
                ? null
                : (_) => [
                    if (user != null)
                      MaterialPageRoute<void>(
                        settings: const RouteSettings(name: '/'),
                        builder: (_) => home,
                      ),
                    MaterialPageRoute<void>(
                      settings: RouteSettings(name: '/?build=$id'),
                      builder: (_) => user == null
                          ? home
                          : SupabaseBuildLink(client: client, jobId: id),
                    ),
                  ],
          );
        },
      );
    }

    ref.watch(deepLinkListenerProvider);
    final authState = ref.watch(authStateChangesProvider);

    return MaterialApp.router(
      debugShowCheckedModeBanner: false,
      locale: locale,
      supportedLocales: AppLocaleUtils.supportedLocales,
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      routerConfig: ref.watch(routerProvider),
      builder: (context, child) {
        final app = TooltipVisibility(
          visible: false,
          child: authState.when(
            skipLoadingOnRefresh: false,
            loading: () => const Scaffold(
              body: Center(child: CircularProgressIndicator.adaptive()),
            ),
            error: (_, _) => Scaffold(
              body: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        context.t.auth.stateError,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: () {
                          ref.invalidate(connectionFirebaseAuthProvider);
                          ref.invalidate(activeConnectionProfileProvider);
                          ref.invalidate(authStateChangesProvider);
                        },
                        child: Text(context.t.common.retry),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            data: (user) => user == null
                ? child ?? const SizedBox.shrink()
                : _AccountSetupGate(child: child ?? const SizedBox.shrink()),
          ),
        );
        if (!kDebugMode) return app;
        return Banner(
          message: 'DEBUG',
          location: BannerLocation.topStart,
          child: app,
        );
      },
    );
  }
}

class _AccountSetupGate extends ConsumerWidget {
  const _AccountSetupGate({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ref
        .watch(accountSetupProvider)
        .when(
          skipLoadingOnRefresh: false,
          loading: () => const Scaffold(
            body: Center(child: CircularProgressIndicator.adaptive()),
          ),
          error: (error, stackTrace) => asyncErrorWidget(
            error,
            stackTrace,
            onRetry: () => ref.invalidate(accountSetupProvider),
          ),
          data: (_) => child,
        );
  }
}
