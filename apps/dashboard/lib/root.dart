import 'package:dashboard/app_strings.dart';
import 'package:dashboard/auth/email_otp_page.dart';
import 'package:dashboard/build_logs/supabase_builds_page.dart';
import 'package:dashboard/dashboard_theme.dart';
import 'package:dashboard/team/supabase_teams_page.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/validation.dart';

class Root extends StatelessWidget {
  const Root({super.key, required this.supabase, this.initialUri});

  final SupabaseClient supabase;
  final Uri? initialUri;

  @override
  Widget build(BuildContext context) {
    final locale = TranslationProvider.of(context).flutterLocale;

    return StreamBuilder<AuthState>(
      key: ObjectKey(supabase),
      stream: supabase.auth.onAuthStateChange,
      builder: (context, state) {
        final session = state.data?.session ?? supabase.auth.currentSession;
        final user = session == null || session.isExpired ? null : session.user;
        final home = user == null
            ? EmailOtpPage(auth: supabase.auth)
            : SupabaseTeamsPage(client: supabase, user: user);
        final uri = initialUri ?? (kIsWeb ? Uri.base : null);
        final id = uri?.queryParametersAll['build']?.singleOrNull;
        final linked = id != null && UuidValidation.isValidUUID(fromString: id);
        return MaterialApp(
          // Discard the editor and its navigation history on account changes.
          key: ValueKey(user?.id),
          debugShowCheckedModeBanner: false,
          title: 'GenuineCI',
          theme: dashboardTheme(),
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
                        : SupabaseBuildLink(client: supabase, jobId: id),
                  ),
                ],
        );
      },
    );
  }
}
