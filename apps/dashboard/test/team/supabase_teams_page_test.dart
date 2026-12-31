import 'dart:async';
import 'dart:convert';

import 'package:dashboard/app_strings.dart';
import 'package:dashboard/auth/auth_provider.dart';
import 'package:dashboard/root.dart';
import 'package:dashboard/utilities/shared_preferences_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _email = 'alice@example.test';

extension on http.Request {
  http.Response json(Object data, {int status = 200, String? range}) =>
      http.Response(
        jsonEncode(data),
        status,
        request: this,
        headers: {
          'content-type': 'application/json; charset=utf-8',
          'content-range': ?range,
        },
      );
}

void main() {
  late ProviderContainer container;

  setUp(() async {
    LocaleSettings.setLocaleSync(AppLocale.ja);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    container = ProviderContainer.test(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        firebaseAuthProvider.overrideWith(
          (_) => fail('Unexpected Firebase login'),
        ),
      ],
    );
  });

  Future<void> pumpApp(
    WidgetTester tester,
    Future<http.Response> Function(http.Request) teams, {
    String host = 'first.example.test',
    bool signedIn = true,
  }) async {
    // Start the SDK's JSON isolate outside the fake test clock.
    late SupabaseClient client;
    await tester.runAsync(() async {
      client = SupabaseClient(
        'https://$host',
        'sb_publishable_test',
        authOptions: const AuthClientOptions(
          authFlowType: AuthFlowType.implicit,
          autoRefreshToken: false,
        ),
        postgrestOptions: const PostgrestClientOptions(retryEnabled: false),
        httpClient: MockClient((request) async {
          return switch (request.url.path) {
            '/auth/v1/otp' || '/auth/v1/logout' => request.json({}),
            '/auth/v1/verify' => request.json({
              'access_token': 'test-session',
              'refresh_token': 'test-refresh',
              'token_type': 'bearer',
              'user': {'id': 'alice', 'email': _email},
            }),
            '/rest/v1/teams' => teams(request),
            _ => throw StateError('Unexpected request to ${request.url.path}'),
          };
        }),
      );
    });
    addTearDown(client.dispose);
    if (signedIn) {
      await client.auth.verifyOTP(
        email: _email,
        token: '012345',
        type: OtpType.email,
      );
    }
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TranslationProvider(child: Root(supabase: client)),
      ),
    );
    await tester.pump();
  }

  testWidgets(
    'OTP loads all visible teams and reload reflects membership removal',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 568);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final requests = <http.Request>[];
      await pumpApp(tester, (request) async {
        requests.add(request);
        return switch (requests.length) {
          1 => request.json([
            {'id': 'a', 'name': 'Zebra'},
          ], range: '0-0/2'),
          2 => request.json([
            {'id': 'b', 'name': 'Alpha'},
          ], range: '0-0/1'),
          _ => request.json([], range: '*/0'),
        };
      }, signedIn: false);

      expect(requests, isEmpty);
      final field = find.byType(TextField);
      await tester.enterText(field, _email);
      await tester.pump();
      await tester.tap(find.text(t.settings.sendVerificationEmail));
      await tester.pumpAndSettle();
      await tester.enterText(field, '012345');
      await tester.pump();
      await tester.tap(find.text(t.auth.login));
      await tester.pumpAndSettle();

      expect(requests, hasLength(2));
      expect(requests.first.method, 'GET');
      expect(requests.first.headers['Authorization'], 'Bearer test-session');
      expect(requests.first.url.queryParameters, {
        'select': 'id,name',
        'order': startsWith('id.asc'),
      });
      expect(requests.last.url.queryParameters['id'], 'gt.a');
      expect(find.text(_email), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Zebra')).dy,
        lessThan(tester.getTopLeft(find.text('Alpha')).dy),
      );

      await tester.tap(find.byTooltip(t.common.reload));
      await tester.pumpAndSettle();
      expect(find.text(t.team.noTeams), findsOneWidget);
      expect(find.text('Zebra'), findsNothing);
      await tester.tap(find.text(t.settings.logout));
      await tester.pumpAndSettle();
      expect(find.text(t.settings.sendVerificationEmail), findsOneWidget);
      expect(find.text(t.team.myTeams), findsNothing);
    },
  );

  testWidgets(
    'distinguishes access denial, offline and empty results without switching to Cloud',
    (tester) async {
      var attempts = 0;
      await pumpApp(
        tester,
        (request) async => switch (++attempts) {
          1 => request.json({
            'code': '42501',
            'message': 'internal details',
          }, status: 403),
          2 => throw http.ClientException('internal details'),
          _ => request.json([], range: '*/0'),
        },
      );
      for (final message in [t.team.accessDenied, t.common.networkFailed]) {
        await tester.pumpAndSettle();
        expect(find.text(message), findsOneWidget);
        expect(find.text(t.team.noTeams), findsNothing);
        expect(find.textContaining('internal details'), findsNothing);
        await tester.tap(find.text(t.common.retry));
      }
      await tester.pumpAndSettle();
      expect(find.text(t.team.noTeams), findsOneWidget);
      expect(container.read(firebaseAuthProvider.exists), isFalse);
    },
  );

  testWidgets('ignores a late response from a previous Supabase connection', (
    tester,
  ) async {
    final pending = Completer<void>();
    await pumpApp(tester, (request) async {
      await pending.future;
      return request.json([
        {'id': 'a', 'name': 'Old team'},
      ], range: '0-0/1');
    });
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    await pumpApp(
      tester,
      (request) async => request.json([
        {'id': 'b', 'name': 'Current team'},
      ], range: '0-0/1'),
      host: 'second.example.test',
    );
    await tester.pumpAndSettle();
    pending.complete();
    await tester.pumpAndSettle();

    expect(find.text('Old team'), findsNothing);
    expect(find.text('Current team'), findsOneWidget);
    expect(container.read(firebaseAuthProvider.exists), isFalse);
  });
}
