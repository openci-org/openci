import 'dart:async';
import 'dart:convert';

import 'package:dashboard/app_strings.dart';
import 'package:dashboard/auth/apple_sign_in_button.dart';
import 'package:dashboard/auth/auth_page.dart';
import 'package:dashboard/auth/auth_provider.dart';
import 'package:dashboard/auth/google_sign_in.dart';
import 'package:dashboard/connections/connection_profile.dart';
import 'package:dashboard/connections/connection_snapshot.dart';
import 'package:dashboard/connections/connection_store.dart';
import 'package:dashboard/connections/connection_store_provider.dart';
import 'package:dashboard/connections/local_development_connection.dart';
import 'package:dashboard/utilities/shared_preferences_provider.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  for (final (localMode, locale) in [
    for (final local in [false, true])
      for (final language in AppLocale.values) (local, language),
  ]) {
    testWidgets(
      'shows the active connection indicator: local=$localMode, locale=$locale',
      (
        tester,
      ) async {
        LocaleSettings.setLocaleSync(locale);
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 700);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final saved = jsonEncode({
          'apiKey': 'saved-key',
          'appId': '1:123:web:saved',
          'projectId': 'saved-production-project',
        });
        SharedPreferences.setMockInitialValues({'sh_firebase_config': saved});
        final prefs = await SharedPreferences.getInstance();
        const cloud = ConnectionProfile(
          id: 'cloud',
          name: 'Cloud',
          apiUrl: 'https://cloud.example.com',
          firebase: {},
        );
        const company = ConnectionProfile(
          id: 'company',
          name: 'Company',
          apiUrl: 'https://company.example.com',
          firebase: {},
        );
        final store = ConnectionStore(prefs, cloud);
        await store.save(
          const ConnectionSnapshot(
            profiles: [cloud, company],
            activeId: 'company',
          ),
        );
        final local = LocalDevelopmentConnection.parse(
          mode: 'true',
          apiUrl: 'http://127.0.0.1:8080',
          emulatorHost: '127.0.0.1',
          emulatorPort: '9099',
        );
        await tester.pumpWidget(
          TranslationProvider(
            child: ProviderScope(
              overrides: [
                sharedPreferencesProvider.overrideWithValue(prefs),
                connectionStoreProvider.overrideWithValue(store),
                localDevelopmentConnectionProvider.overrideWithValue(
                  localMode ? local : null,
                ),
              ],
              child: const MaterialApp(home: AuthPage()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('Local Auth Emulator · demo-openci'),
          localMode ? findsOneWidget : findsNothing,
        );
        expect(
          find.text('Company'),
          localMode ? findsNothing : findsOneWidget,
        );
        expect(find.text(t.auth.signInSubtitle), findsOneWidget);
        expect(find.text(t.auth.createAccount), findsNothing);
        expect(find.text(t.auth.continueWithGoogle), findsOneWidget);
        expect(find.text(t.auth.enterEmail), findsNothing);
        expect(find.text(t.auth.enterPassword), findsNothing);
        await tester.ensureVisible(
          find.widgetWithText(OutlinedButton, t.auth.login),
        );
        await tester.tap(find.widgetWithText(OutlinedButton, t.auth.login));
        await tester.pumpAndSettle();
        expect(find.text(t.auth.enterEmail), findsOneWidget);
        expect(find.text(t.auth.enterPassword), findsOneWidget);
        await tester.ensureVisible(find.byType(DropdownButton<String>));
        await tester.tap(find.byType(DropdownButton<String>));
        await tester.pumpAndSettle();
        await tester.tap(
          find.text(locale == AppLocale.en ? '日本語' : 'English').last,
        );
        await tester.pumpAndSettle();
        expect(find.text(t.auth.enterEmail), findsOneWidget);
        expect(find.text(t.auth.enterPassword), findsOneWidget);
        expect(prefs.getString('sh_firebase_config'), saved);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'Mac offers Apple alongside Google with the same terms requirement',
    (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        (_) async => null,
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          SystemChannels.platform_views,
          null,
        ),
      );
      await _pumpSignup(tester);
      final apple = find.byType(AppleSignInButton);
      expect(
        tester.widget<AppleSignInButton>(apple).label,
        t.auth.continueWithApple,
      );
      expect(find.text(t.auth.googleSignupOnly), findsNothing);
      expect(tester.widget<AppleSignInButton>(apple).onPressed, isNotNull);
      await tester.ensureVisible(find.byType(Checkbox));
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();
      expect(tester.widget<AppleSignInButton>(apple).onPressed, isNull);
    },
    skip: kIsWeb,
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  for (final profileId in ['cloud', 'company', localDevelopmentProfileId]) {
    testWidgets('$profileId registers with Google in the selected connection', (
      tester,
    ) async {
      final setup = await _pumpSignup(tester, profileId: profileId);
      expect(find.text(t.auth.createAccount), findsNothing);
      expect(find.text(t.auth.existingEmailAccount), findsOneWidget);
      await tester.tap(
        find.widgetWithText(FilledButton, t.auth.continueWithGoogle),
      );
      await tester.pumpAndSettle();
      expect(setup.google.calls, 1);
      expect(setup.google.auth, same(setup.auth));
      expect(find.text(t.auth.enterEmail), findsNothing);
      expect(find.text(t.auth.enterPassword), findsNothing);
    });
  }

  testWidgets(
    'existing Google users authenticate too',
    (tester) async {
      final setup = await _pumpSignup(tester, isNewUser: false);
      await tester.tap(
        find.widgetWithText(FilledButton, t.auth.continueWithGoogle),
      );
      await tester.pumpAndSettle();
      expect(setup.google.calls, 1);
    },
  );

  testWidgets('canceling Google sign-in leaves the form usable', (
    tester,
  ) async {
    final setup = await _pumpSignup(tester, cancel: true);
    final button = find.widgetWithText(FilledButton, t.auth.continueWithGoogle);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(setup.google.calls, 1);
    expect(find.byType(SnackBar), findsNothing);
    expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
  });

  testWidgets('Google signup requires agreement to the terms', (tester) async {
    final setup = await _pumpSignup(tester);
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    final button = find.widgetWithText(FilledButton, t.auth.continueWithGoogle);
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    expect(setup.google.calls, 0);
  });

  testWidgets('existing email and password users can still sign in', (
    tester,
  ) async {
    final setup = await _pumpSignup(tester);
    await tester.enterText(
      find.byType(TextFormField).at(0),
      'existing@example.com',
    );
    await tester.enterText(
      find.byType(TextFormField).at(1),
      'existing-password',
    );
    final button = find.widgetWithText(OutlinedButton, t.auth.login);
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(setup.auth.logins, [('existing@example.com', 'existing-password')]);
    expect(setup.google.calls, 0);
  });

  testWidgets('provider conflicts direct the user to their existing login', (
    tester,
  ) async {
    final pending = Completer<UserCredential>();
    final setup = await _pumpSignup(tester, credential: pending.future);
    final button = find.widgetWithText(FilledButton, t.auth.continueWithGoogle);
    await tester.tap(button);
    await tester.pump();
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    expect(
      tester
          .widget<OutlinedButton>(
            find.widgetWithText(OutlinedButton, t.auth.login),
          )
          .onPressed,
      isNull,
    );
    pending.completeError(
      FirebaseAuthException(code: 'account-exists-with-different-credential'),
    );
    await tester.pumpAndSettle();
    expect(find.text(t.auth.googleAccountConflict), findsOneWidget);
    expect(setup.google.calls, 1);
    expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
  });

  testWidgets('finishes authentication after the auth page is disposed', (
    tester,
  ) async {
    final credential = Completer<UserCredential>();
    final setup = await _pumpSignup(tester, credential: credential.future);

    await tester.tap(
      find.widgetWithText(FilledButton, t.auth.continueWithGoogle),
    );
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    credential.complete(_Credential());
    await tester.pumpAndSettle();

    expect(setup.google.calls, 1);
    expect(tester.takeException(), isNull);
  });
}

Future<
  ({
    ProviderContainer container,
    SharedPreferences prefs,
    _Auth auth,
    _GoogleSignIn google,
  })
>
_pumpSignup(
  WidgetTester tester, {
  Future<UserCredential>? credential,
  bool isNewUser = true,
  bool cancel = false,
  String profileId = 'cloud',
}) async {
  SharedPreferences.setMockInitialValues({
    'selected_team_id:$profileId': 'previous-team',
  });
  final prefs = await SharedPreferences.getInstance();
  const cloud = ConnectionProfile(
    id: 'cloud',
    name: 'Cloud',
    apiUrl: 'https://cloud.example.com',
    firebase: {},
  );
  const company = ConnectionProfile(
    id: 'company',
    name: 'Company',
    apiUrl: 'https://company.example.com',
    firebase: {},
  );
  final store = ConnectionStore(prefs, cloud);
  await store.save(
    ConnectionSnapshot(
      profiles: [cloud, company],
      activeId: profileId == 'company' ? 'company' : 'cloud',
    ),
  );
  final local = profileId == localDevelopmentProfileId
      ? LocalDevelopmentConnection.parse(
          mode: 'true',
          apiUrl: 'http://127.0.0.1:8080',
          emulatorHost: '127.0.0.1',
          emulatorPort: '9099',
        )
      : null;
  final auth = _Auth();
  final google = _GoogleSignIn(
    credential,
    isNewUser: isNewUser,
    cancel: cancel,
  );
  final container = ProviderContainer.test(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      connectionStoreProvider.overrideWithValue(store),
      localDevelopmentConnectionProvider.overrideWithValue(local),
      firebaseAuthProvider.overrideWith((ref) async => auth),
      googleSignInProvider.overrideWithValue(google),
    ],
  );
  await tester.pumpWidget(
    TranslationProvider(
      child: UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: AuthPage()),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.ensureVisible(
    find.widgetWithText(FilledButton, t.auth.continueWithGoogle),
  );
  return (
    container: container,
    prefs: prefs,
    auth: auth,
    google: google,
  );
}

class _Auth extends Fake implements FirebaseAuth {
  final logins = <(String, String)>[];

  @override
  Future<UserCredential> signInWithEmailAndPassword({
    required String email,
    required String password,
  }) async {
    logins.add((email, password));
    return _Credential(isNewUser: false);
  }
}

class _GoogleSignIn extends Fake implements GoogleSignInService {
  _GoogleSignIn(
    this.credential, {
    required this.isNewUser,
    required this.cancel,
  });

  final Future<UserCredential>? credential;
  final bool isNewUser;
  final bool cancel;
  int calls = 0;
  FirebaseAuth? auth;

  @override
  Future<UserCredential?> signIn(FirebaseAuth auth) async {
    this.auth = auth;
    calls++;
    if (cancel) return null;
    return credential ?? _Credential(isNewUser: isNewUser);
  }
}

class _Credential extends Fake implements UserCredential {
  _Credential({this.isNewUser = true});
  final bool isNewUser;

  @override
  User get user => _User();

  @override
  AdditionalUserInfo get additionalUserInfo =>
      AdditionalUserInfo(isNewUser: isNewUser);
}

class _User extends Fake implements User {
  @override
  String get uid => 'new-user';

  @override
  Future<String?> getIdToken([bool forceRefresh = false]) async =>
      'credential-token';
}
