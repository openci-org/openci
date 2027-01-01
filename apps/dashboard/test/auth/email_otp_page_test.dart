import 'dart:convert';

import 'package:dashboard/app_strings.dart';
import 'package:dashboard/auth/email_otp_page.dart';
import 'package:dashboard/dashboard_theme.dart';
import 'package:dashboard/settings/language_selector.dart';
import 'package:dashboard/utilities/shared_preferences_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _email = 'tester@example.test';

void main() {
  late List<Map<String, dynamic>> requests;

  Future<void> pump(
    WidgetTester tester, {
    AppLocale locale = AppLocale.ja,
  }) async {
    requests = [];
    final auth = GoTrueClient(
      url: 'https://example.test',
      autoRefreshToken: false,
      flowType: AuthFlowType.implicit,
      httpClient: MockClient((request) async {
        requests.add(jsonDecode(request.body) as Map<String, dynamic>);
        if (request.url.path == '/verify') {
          return http.Response('{"error_code":"otp_expired"}', 403);
        }
        return http.Response('{}', 200);
      }),
    );
    addTearDown(auth.dispose);
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(320, 568);
    addTearDown(tester.view.reset);
    LocaleSettings.setLocaleSync(locale);
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
        child: TranslationProvider(
          child: MaterialApp(
            locale: locale.flutterLocale,
            supportedLocales: AppLocaleUtils.supportedLocales,
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: dashboardTheme(),
            home: EmailOtpPage(auth: auth),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets('terms gate registration, changing email keeps the address', (
    tester,
  ) async {
    await pump(tester);
    final field = find.byType(TextField);
    await tester.enterText(field, _email);
    await tap(tester, find.byType(Checkbox));
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    await tap(tester, find.byType(Checkbox));
    await tap(tester, find.text(t.settings.sendVerificationEmail));
    expect(requests.single['create_user'], isTrue);
    expect(find.text(t.auth.verifyRegistration), findsOneWidget);
    expect(find.text(_email), findsOneWidget);
    expect(tester.widget<TextField>(field).obscureText, isTrue);
    await tap(tester, find.text(t.auth.changeEmail));
    expect(tester.widget<TextField>(field).controller!.text, _email);
    expect(find.text(t.auth.createAccount), findsOneWidget);
  });

  testWidgets(
    'returning users can correct expired codes and resend without registering',
    (tester) async {
      await pump(tester, locale: AppLocale.en);
      final field = find.byType(TextField);
      await tap(tester, find.text(t.auth.switchToLogin));
      expect(find.byType(Checkbox), findsNothing);
      await tester.enterText(field, _email);
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pumpAndSettle();
      expect(requests.single['create_user'], isFalse);
      expect(find.text(t.auth.codeExpiry), findsOneWidget);

      await tester.enterText(field, '01 23-456');
      await tester.pumpAndSettle();
      await tap(tester, find.widgetWithText(FilledButton, t.auth.login));
      expect(requests.last['token'], '012345');
      expect(find.text(t.auth.invalidCode), findsOneWidget);
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);

      await tap(tester, find.text(t.auth.resendCode));
      expect(requests.last['create_user'], isFalse);
      expect(requests.last['email'], _email);
      expect(find.text(t.auth.codeResent), findsOneWidget);
      expect(find.text(t.auth.resendCode), findsNothing);
      await tester.pump(const Duration(seconds: 5));
      expect(find.text(t.auth.resendCode), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text(t.auth.welcomeBack), findsOneWidget);
      await tap(tester, find.byIcon(Icons.arrow_back));
      expect(find.text(t.auth.createAccount), findsOneWidget);
    },
  );

  testWidgets('the language selector remains available before authentication', (
    tester,
  ) async {
    await pump(tester);
    await tap(tester, find.byTooltip(t.language.label));
    expect(find.byType(LanguageSelector), findsOneWidget);
    await tap(tester, find.text(t.common.close));
    expect(find.byType(LanguageSelector), findsNothing);
  });
}
