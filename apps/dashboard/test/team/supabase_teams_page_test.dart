import 'dart:async';
import 'dart:convert';

import 'package:dashboard/app_strings.dart';
import 'package:dashboard/billing/supabase_billing_page.dart';
import 'package:dashboard/root.dart';
import 'package:dashboard/utilities/shared_preferences_provider.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import '../admin/admin_dashboard_scenarios.dart';

class _Launcher extends UrlLauncherPlatform {
  String? url;

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    this.url = url;
    return true;
  }
}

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
  Uri? billingUri;

  setUp(() async {
    billingUri = null;
    LocaleSettings.setLocaleSync(AppLocale.ja);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    container = ProviderContainer.test(
      overrides: [
        supabaseBillingUriProvider.overrideWith((_) => billingUri),
        sharedPreferencesProvider.overrideWithValue(prefs),
      ],
    );
  });

  Future<SupabaseClient> pumpApp(
    WidgetTester tester,
    Future<http.Response> Function(http.Request) teams, {
    Size viewport = const Size(800, 900),
    String host = 'first.example.test',
    String userId = 'alice',
    Future<http.Response> Function(http.Request)? members,
    http.Response Function(http.Request)? repositories,
    http.Response Function(http.Request)? builds,
    http.Response Function(http.Request)? workflows,
    http.Response Function(http.Request)? secrets,
    http.Response Function(http.Request)? billing,
    http.Response Function(http.Request)? admin,
    bool signedIn = true,
    Uri? initialUri,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = viewport;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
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
            '/rest/v1/rpc/is_platform_admin' => request.json(admin != null),
            '/rest/v1/rpc/admin_dashboard' ||
            '/rest/v1/rpc/admin_set_notifications' ||
            '/rest/v1/rpc/admin_reset_usage' => admin!(request),
            '/auth/v1/otp' || '/auth/v1/logout' => request.json({}),
            '/auth/v1/verify' => request.json({
              'access_token': 'test-session',
              'refresh_token': 'test-refresh',
              'token_type': 'bearer',
              'user': {'id': userId, 'email': _email},
            }),
            '/rest/v1/team_secrets' ||
            '/functions/v1/team-secrets' => secrets!(request),
            '/functions/v1/billing' => billing!(request),
            '/rest/v1/build_jobs' ||
            '/rest/v1/build_log_chunks' ||
            '/rest/v1/rpc/build_preview' ||
            '/rest/v1/rpc/retry_build' ||
            '/rest/v1/rpc/cancel_build' => builds!(request),
            '/rest/v1/flow_drafts' ||
            '/rest/v1/rpc/save_flow_draft' ||
            '/rest/v1/rpc/delete_flow_draft' ||
            '/functions/v1/workflow-ai' =>
              workflows?.call(request) ?? request.json([], range: '*/0'),
            '/rest/v1/github_repositories' =>
              repositories?.call(request) ?? request.json([]),
            '/rest/v1/rpc/list_team_members' when members == null =>
              request.json([
                {'user_id': userId, 'email': _email},
              ]),
            '/rest/v1/rpc/list_team_members' ||
            '/rest/v1/rpc/add_team_member' ||
            '/rest/v1/rpc/remove_team_member' => members!(request),
            '/rest/v1/teams' ||
            '/rest/v1/rpc/create_team' ||
            '/rest/v1/rpc/delete_team' ||
            '/rest/v1/rpc/ensure_initial_team' => teams(request),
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
        child: TranslationProvider(
          child: Root(supabase: client, initialUri: initialUri),
        ),
      ),
    );
    await tester.pump();
    return client;
  }

  Future<void> openTeams(WidgetTester tester) async {
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.githubApp.switchTeam));
    await tester.pump();
  }

  Future<void> closeTeams(WidgetTester tester) async {
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
  }

  adminDashboardScenarios((tester, viewport, load) async {
    await pumpApp(
      tester,
      (request) async => request.json([
        {'id': 'a', 'name': 'First'},
      ], range: '0-0/1'),
      viewport: viewport,
      admin: (request) => request.json(load(request)),
    );
  });

  testWidgets(
    'OTP loads all visible teams and reload reflects membership removal',
    (tester) async {
      final requests = <http.Request>[];
      await pumpApp(
        tester,
        (request) async {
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
        },
        viewport: const Size(320, 568),
        signedIn: false,
      );

      expect(requests, isEmpty);
      final field = find.byType(TextField);
      await tester.enterText(field, _email);
      await tester.pump();
      await tester.tap(find.text(t.settings.sendVerificationEmail));
      await tester.pumpAndSettle();
      await tester.enterText(field, '012345');
      await tester.pump();
      await tester.tap(find.text(t.auth.verifyRegistration));
      await tester.pumpAndSettle();

      await openTeams(tester);
      await tester.pumpAndSettle();
      expect(requests, hasLength(2));
      expect(find.text('運営管理'), findsNothing);
      expect(requests.first.method, 'GET');
      expect(requests.first.headers['Authorization'], 'Bearer test-session');
      expect(requests.first.url.queryParameters, {
        'select': 'id,name',
        'order': startsWith('id.asc'),
      });
      expect(requests.last.url.queryParameters['id'], 'gt.a');
      expect(find.text(_email), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Zebra').first).dy,
        lessThan(tester.getTopLeft(find.text('Alpha')).dy),
      );

      await tester.tap(find.byTooltip(t.common.reload));
      await tester.pumpAndSettle();
      expect(find.text(t.team.noTeams), findsOneWidget);
      expect(requests, hasLength(3));
      expect(find.text('Zebra'), findsNothing);
      await tester.tap(find.text(t.settings.logout));
      await tester.pumpAndSettle();
      expect(find.text(t.settings.confirmLogout), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, t.settings.logout).last);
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
          4 => http.Response('', 204, request: request),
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
  });

  testWidgets(
    'First login creates a team and a validated rename updates both rows',
    (tester) async {
      final requests = <http.Request>[];
      final pendingSave = Completer<void>();
      String? name;
      await pumpApp(tester, (request) async {
        requests.add(request);
        if (request.method == 'POST') {
          name = jsonDecode(request.body)['team_name'] as String;
          return http.Response('', 204, request: request);
        }
        if (request.method == 'PATCH') {
          await pendingSave.future;
          name = jsonDecode(request.body)['name'] as String;
          return request.json([
            {'id': 'alice'},
          ]);
        }
        return name == null
            ? request.json([], range: '*/0')
            : request.json([
                {'id': 'alice', 'name': name},
              ], range: '0-0/1');
      });
      await openTeams(tester);
      await tester.pumpAndSettle();
      expect(requests.map((r) => r.method), ['GET', 'POST', 'GET']);
      expect(requests[1].url.path, '/rest/v1/rpc/ensure_initial_team');
      expect(jsonDecode(requests[1].body), {'team_name': 'Alice のチーム'});
      expect(find.text('Alice のチーム'), findsNWidgets(2));

      await tester.tap(find.byTooltip(t.team.editName));
      await tester.pumpAndSettle();
      expect(find.text(t.team.editNameHint), findsOneWidget);
      final field = find.byType(TextFormField);
      expect(find.text('Alice のチーム'), findsOneWidget);
      await tester.tap(field);
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();
      await tester.enterText(field, '  ');
      await tester.tap(find.text(t.team.saveChanges));
      await tester.pumpAndSettle();
      expect(find.text(t.team.enterTeamName), findsOneWidget);
      expect(requests, hasLength(3));

      await tester.enterText(field, '  Mobile Lab  ');
      await tester.pumpAndSettle();
      expect(find.text(t.team.enterTeamName), findsNothing);
      await tester.tap(find.text(t.team.saveChanges));
      await tester.tap(find.text(t.team.saveChanges));
      await tester.pump();
      expect(requests, hasLength(4));
      expect(requests.last.url.queryParameters['id'], 'eq.alice');
      expect(jsonDecode(requests.last.body), {'name': 'Mobile Lab'});
      pendingSave.complete();
      await tester.pumpAndSettle();
      expect(find.text(t.team.nameChanged), findsOneWidget);
      expect(find.text('Mobile Lab'), findsNWidgets(2));
      expect(requests.where((r) => r.method == 'POST'), hasLength(1));
    },
  );

  testWidgets(
    'Creating a team validates, retries once and selects the new ID',
    (tester) async {
      final attempts = <http.Request>[];
      final firstAttempt = Completer<void>();
      Future<http.Response> respond(http.Request request) async {
        if (request.method == 'POST') {
          attempts.add(request);
          if (attempts.length == 1) {
            await firstAttempt.future;
            throw http.ClientException('response lost');
          }
          return request.json('b');
        }
        final teams = [
          {'id': 'a', 'name': 'First'},
          if (attempts.isNotEmpty) {'id': 'b', 'name': 'Mobile Lab'},
        ];
        return request.json(
          teams,
          range: '0-${teams.length - 1}/${teams.length}',
        );
      }

      await pumpApp(tester, respond);
      await openTeams(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text(t.team.newTeam));
      await tester.pumpAndSettle();
      expect(find.text(t.team.newTeamHint), findsOneWidget);
      final field = find.byType(TextFormField);
      await tester.enterText(field, '　');
      await tester.tap(find.text(t.team.create));
      await tester.pumpAndSettle();
      expect(find.text(t.team.enterTeamName), findsOneWidget);
      expect(attempts, isEmpty);

      await tester.enterText(field, ' Mobile Lab ');
      await tester.pumpAndSettle();
      await tester.tap(find.text(t.team.create));
      await tester.tap(find.text(t.team.create));
      await tester.pump();
      expect(attempts, hasLength(1));
      expect(find.text(t.team.creating), findsOneWidget);
      firstAttempt.complete();
      await tester.pumpAndSettle();
      expect(find.text(t.team.creationFailed), findsOneWidget);
      expect(find.text(' Mobile Lab '), findsOneWidget);
      await tester.tap(find.text(t.team.tryAgain));
      await tester.pumpAndSettle();
      expect(attempts, hasLength(2));
      expect(attempts.first.url.path, '/rest/v1/rpc/create_team');
      expect(attempts.last.body, attempts.first.body);
      expect(jsonDecode(attempts.last.body), {
        'team_name': 'Mobile Lab',
        'request_id': isNotEmpty,
      });
      expect(find.text(t.team.created), findsOneWidget);
      expect(find.text('Mobile Lab'), findsNWidgets(2));
      await pumpApp(tester, respond);
      await openTeams(tester);
      await tester.pumpAndSettle();
      expect(find.text('Mobile Lab'), findsNWidgets(2));
    },
  );

  testWidgets(
    'Team selection is scoped to the user and server and follows membership changes',
    (tester) async {
      var includeSecond = true;
      Future<http.Response> respond(http.Request request) async =>
          request.json([
            {'id': 'a', 'name': 'First'},
            if (includeSecond) {'id': 'b', 'name': 'Second'},
          ], range: includeSecond ? '0-1/2' : '0-0/1');

      await pumpApp(tester, respond);
      await openTeams(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Second'));
      await tester.pumpAndSettle();
      expect(find.text('Second'), findsNWidgets(2));

      await pumpApp(tester, respond, userId: 'bob');
      await openTeams(tester);
      await tester.pumpAndSettle();
      expect(find.text('First'), findsNWidgets(2));
      await pumpApp(tester, respond, host: 'second.example.test');
      await openTeams(tester);
      await tester.pumpAndSettle();
      expect(find.text('First'), findsNWidgets(2));
      await pumpApp(tester, respond);
      await openTeams(tester);
      await tester.pumpAndSettle();
      expect(find.text('Second'), findsNWidgets(2));

      includeSecond = false;
      await tester.tap(find.byTooltip(t.common.reload));
      await tester.pumpAndSettle();
      expect(find.text('Second'), findsNothing);
      expect(find.text('First'), findsNWidgets(2));
      includeSecond = true;
      await pumpApp(tester, respond);
      await openTeams(tester);
      await tester.pumpAndSettle();
      expect(find.text('First'), findsNWidgets(2));
    },
  );

  Future<http.Response> twoTeams(http.Request request) async => request.json([
    {'id': 'a', 'name': 'First'},
    {'id': 'b', 'name': 'Second'},
  ], range: '0-1/2');

  Future<void> settleFunctions(
    WidgetTester tester,
    bool Function() done,
  ) async {
    // Supabase Functions encodes requests and decodes responses in a real isolate.
    for (var i = 0; i < 100; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 1)),
      );
      await tester.pump(const Duration(milliseconds: 16));
      if (done()) break;
    }
    await tester.pumpAndSettle();
  }

  testWidgets('Stripe returns to a visible team once, using the OTP session', (
    tester,
  ) async {
    billingUri = Uri.parse('https://dashboard.test/?billing=b');
    var calls = 0;
    await pumpApp(
      tester,
      twoTeams,
      billing: (request) {
        calls++;
        expect(request.headers['Authorization'], 'Bearer test-session');
        expect(jsonDecode(request.body), {'action': 'status', 'teamId': 'b'});
        return request.json({
          'billingEnabled': true,
          'canManageBilling': true,
          'canStartCi': true,
          'blockReason': '',
          'cardSetupStatus': 'registered',
        });
      },
    );
    await settleFunctions(
      tester,
      () => find.text(t.billing.cardRegistered).evaluate().isNotEmpty,
    );
    expect(find.text(t.billing.cardRegistered), findsOneWidget);
    expect(find.text(t.billing.returnedFromStripe), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byType(SupabaseBillingPage), findsNothing);
    expect(calls, 1);
  });

  testWidgets('a Stripe return cannot open another team', (tester) async {
    billingUri = Uri.parse('https://dashboard.test/?billing=another-team');
    await pumpApp(
      tester,
      twoTeams,
      billing: (_) => fail('Unexpected billing request'),
    );
    await tester.pumpAndSettle();
    expect(find.byType(SupabaseBillingPage), findsNothing);
  });

  const self = {'user_id': 'alice', 'email': _email};
  const guest = {'user_id': 'bob', 'email': 'bob@example.test'};

  Future<void> tap(WidgetTester tester, Finder target) async {
    if (target.evaluate().isEmpty) {
      await tester.scrollUntilVisible(target, 180);
    }
    await tester.ensureVisible(target);
    await tester.pump();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  http.Response connectedRepo(http.Request request) => request.json([
    {
      'repository_id': 7,
      'installation_id': 1,
      'host': 'github.com',
      'full_name': 'org/mobile',
      'default_branch': 'develop',
      'needs_authorization': false,
    },
  ]);

  testWidgets(
    'Team drafts support manual edits, reviewed AI edits and deletion',
    (tester) async {
      final s = t.flowEditor;
      Map<String, dynamic>? row;
      Map<String, dynamic>? sent;
      var writes = 0;
      await pumpApp(
        tester,
        twoTeams,
        viewport: const Size(390, 844),
        builds: (request) => request.json([]),
        repositories: connectedRepo,
        workflows: (request) {
          expect(request.headers['Authorization'], 'Bearer test-session');
          if (request.url.path.endsWith('/flow_drafts')) {
            expect(request.url.queryParameters['team_id'], 'eq.a');
            return request.json([?row], range: row == null ? '*/0' : '0-0/1');
          }
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          if (request.url.path.endsWith('/workflow-ai')) {
            sent = body;
            return request.json({
              'flow': {
                'branch': 'develop',
                'pullRequest': ['analyze', 'test'],
                'push': ['format', 'web'],
              },
            });
          }
          expect(body['p_team_id'], 'a');
          expect(body['p_repository_id'], 7);
          expect(body['p_id'], row?['id']);
          expect(body['p_version'], row?['version']);
          if (request.url.path.endsWith('/delete_flow_draft')) {
            row = null;
            return http.Response('', 204);
          }
          expect(request.url.path, '/rest/v1/rpc/save_flow_draft');
          row = {
            'id': 'draft',
            'version': ++writes,
            'repository_id': 7,
            'path': body['p_path'],
            'spec': body['p_spec'],
          };
          return request.json(row!);
        },
      );
      await tester.pumpAndSettle();
      await tap(tester, find.byIcon(Icons.account_tree_outlined).last);
      await tap(tester, find.text(s.create));
      await tester.enterText(find.byType(TextFormField).first, 'Mobile CI');
      await tester.enterText(
        find.byType(TextFormField).last,
        'openci/../ci.dart',
      );
      await tap(tester, find.widgetWithText(FilledButton, s.create).last);
      expect(find.text(s.pathError), findsOneWidget);
      await tester.enterText(
        find.byType(TextFormField).last,
        'openci/mobile.dart',
      );
      await tap(tester, find.widgetWithText(FilledButton, s.create).last);
      await tap(tester, find.byTooltip('${s.push} · ${s.addStep}'));
      await tap(tester, find.text(s.format));
      await tap(tester, find.text(s.save));
      expect(writes, 1);
      expect(row!['path'], 'openci/mobile.dart');
      expect(row!['spec']['push'], ['format']);
      expect(sent, isNull);
      await tap(tester, find.byType(BackButton));
      expect(find.text(s.drafts), findsOneWidget);
      await tap(tester, find.text('Mobile CI'));
      await tap(tester, find.text(s.ai));
      await tap(tester, find.text(s.webExample));
      await tester.ensureVisible(find.text(s.ask));
      await tester.pump();
      await tester.tap(find.text(s.ask));
      await settleFunctions(
        tester,
        () => find.text(s.review).evaluate().isNotEmpty,
      );
      expect(sent, {
        'teamId': 'a',
        'repositoryId': 7,
        'instruction': s.webExample,
        'flow': {
          'branch': 'develop',
          'pullRequest': ['analyze', 'test'],
          'push': ['format'],
        },
      });
      expect(find.text(s.review), findsOneWidget);
      expect(find.textContaining('+  ${s.format} → ${s.web}'), findsOneWidget);
      expect(writes, 1);
      await tap(tester, find.text(s.apply));
      expect(writes, 1);
      await tap(tester, find.text(s.code));
      final code = tester
          .widgetList<SelectableText>(find.byType(SelectableText))
          .map((text) => text.data)
          .whereType<String>()
          .join();
      expect(code, contains('CITrigger.push'));
      expect(code, contains('ci.flutter.buildWeb'));
      await tap(tester, find.text(s.save));
      expect(writes, 2);
      expect(row!['spec']['push'], ['format', 'web']);
      await tap(tester, find.byTooltip(s.deleteDraft));
      await tap(tester, find.text(t.common.delete));
      expect(row, isNull);
      expect(find.text(s.drafts), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('AI unavailable or invalid never replaces a manual flow', (
    tester,
  ) async {
    LocaleSettings.setLocaleSync(AppLocale.en);
    final s = t.flowEditor;
    var attempts = 0;
    await pumpApp(
      tester,
      twoTeams,
      viewport: const Size(320, 568),
      builds: (request) => request.json([]),
      repositories: connectedRepo,
      workflows: (request) {
        if (request.url.path.endsWith('/flow_drafts')) {
          return request.json([], range: '*/0');
        }
        expect(request.url.path, '/functions/v1/workflow-ai');
        attempts++;
        return switch (attempts) {
          1 => request.json({'error': 'unavailable'}, status: 503),
          2 => request.json({'error': 'rate_limited'}, status: 429),
          _ => request.json({
            'flow': {
              'branch': 'main',
              'push': ['custom command'],
              'pullRequest': [],
            },
          }),
        };
      },
    );
    await tester.pumpAndSettle();
    await tap(tester, find.byIcon(Icons.account_tree_outlined).last);
    await tap(tester, find.text(s.create));
    await tap(tester, find.widgetWithText(FilledButton, s.create).last);
    await tap(tester, find.text(s.ai));
    await tester.enterText(find.byType(TextField), 'Add format');
    await tester.pump();
    for (final message in [s.unavailable, s.quota, s.aiError]) {
      await tester.ensureVisible(find.text(s.ask));
      await tester.pump();
      await tester.tap(find.text(s.ask));
      await settleFunctions(
        tester,
        () => find.text(message).evaluate().isNotEmpty,
      );
      expect(find.text(message), findsOneWidget);
      expect(find.text(s.apply), findsNothing);
    }
    await tap(tester, find.text(s.manual));
    expect(find.text(s.analyze), findsOneWidget);
    await tap(tester, find.byType(BackButton));
    await tap(tester, find.text(t.common.cancel));
    expect(find.text(s.save), findsOneWidget);
    await tap(tester, find.byType(BackButton));
    await tap(tester, find.text(s.discard));
    expect(find.text(s.create), findsOneWidget);
    expect(attempts, 3);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Flow uses the latest run per repository and links a specific step',
    (tester) async {
      final calls = <String>[];
      final jobs = [
        for (final (number, repo) in [
          (12, 'org/app'),
          (11, 'org/client'),
          (10, 'org/app'),
        ])
          {
            'id': 'job$number',
            'repository_full_name': repo,
            'workflow_name': 'Flutter CI/CD',
            'status': 'succeeded',
            'run_number': number,
            'created_at': '2026-12-30T05:42:21Z',
            'build_runs': [
              {
                'build_steps': [
                  for (final i in [1, 2])
                    {
                      'id': 's$i',
                      'position': i,
                      'status': 'succeeded',
                      'exit_code': 0,
                    },
                ],
              },
            ],
          },
      ];
      await pumpApp(
        tester,
        twoTeams,
        viewport: const Size(390, 844),
        builds: (request) {
          final query = request.url.queryParameters;
          expect(query['team_id'], 'eq.b');
          if (request.url.path.endsWith('/build_log_chunks')) {
            calls.add(query['step_id']!);
            return request.json([
              {
                'sequence': 1,
                'entries': [
                  {'stream': 'stdout', 'text': 'hello'},
                ],
              },
            ]);
          }
          final id = query['id'];
          if (id == null) return request.json(jobs);
          return request.json(
            jobs.singleWhere((row) => id == 'eq.${row['id']}'),
          );
        },
      );
      await openTeams(tester);
      await tester.pumpAndSettle();
      await tap(tester, find.text('Second'));
      await closeTeams(tester);
      await tap(tester, find.byIcon(Icons.account_tree_outlined).last);
      expect(find.textContaining('#12'), findsOneWidget);
      expect(find.textContaining('#10'), findsNothing);
      expect(calls, isEmpty);
      await tap(tester, find.text('org/app'));
      expect(find.text('org/app'), findsNWidgets(2));
      await tap(tester, find.text('org/client'));
      expect(find.textContaining('#11'), findsOneWidget);
      expect(find.textContaining('#12'), findsNothing);
      await tap(tester, find.text(t.logs.step(number: 1)));
      expect(calls, ['eq.s1']);
      await tap(tester, find.byType(BackButton));
      expect(find.textContaining('#11'), findsOneWidget);
      await tap(tester, find.byIcon(Icons.settings_outlined));
      await openTeams(tester);
      await tester.pumpAndSettle();
      await tap(tester, find.text('First'));
      await closeTeams(tester);
      await tester.pump(const Duration(seconds: 6));
      expect(tester.takeException(), isNull);
    },
  );

  for (final locale in AppLocale.values) {
    testWidgets(
      'Empty flows link to connections and keep selection on resize (${locale.languageTag})',
      (tester) async {
        LocaleSettings.setLocaleSync(locale);
        await pumpApp(
          tester,
          twoTeams,
          viewport: const Size(320, 568),
          builds: (request) => request.json([]),
        );
        await tester.pumpAndSettle();
        expect(find.byType(NavigationBar), findsOneWidget);
        expect(find.byType(NavigationRail), findsNothing);
        await tap(tester, find.byIcon(Icons.account_tree_outlined).last);
        expect(find.text(t.settings.connectionHint), findsOneWidget);
        await tap(tester, find.text(t.githubApp.connect));
        expect(find.text(t.settings.services), findsOneWidget);
        for (final size in [const Size(900, 700), const Size(1260, 900)]) {
          tester.view.physicalSize = size;
          await tester.pumpAndSettle();
          expect(find.byType(NavigationBar), findsNothing);
          expect(
            tester
                .widget<NavigationRail>(find.byType(NavigationRail))
                .selectedIndex,
            2,
          );
          expect(find.text(t.settings.services), findsOneWidget);
        }
        await tap(tester, find.byIcon(Icons.settings_outlined));
        await tap(tester, find.text(t.settings.logout));
        expect(find.text(t.settings.confirmLogout), findsOneWidget);
        await tap(tester, find.text(t.common.cancel));
        expect(find.text(t.githubApp.switchTeam), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  Future<void> submitSecret(WidgetTester tester, String action) async {
    final target = find.text(action);
    await tester.ensureVisible(target);
    await tester.pump();
    await tester.tap(target);
    await tester.pump();
    await settleFunctions(
      tester,
      () => find.byType(LinearProgressIndicator).evaluate().isEmpty,
    );
  }

  testWidgets(
    'Team secrets are write-only through add, rename, rotate and delete',
    (tester) async {
      addTearDown(tester.view.resetViewInsets);

      final writes = <Map<String, dynamic>>[];
      String? name;
      await pumpApp(
        tester,
        twoTeams,
        viewport: const Size(320, 568),
        secrets: (request) {
          expect(request.headers['Authorization'], 'Bearer test-session');
          if (request.method == 'GET') {
            final query = request.url.queryParameters;
            expect(query['team_id'], 'eq.b');
            expect(query['select'], 'id,team_id,name,created_at,updated_at');
            expect(query['order'], startsWith('updated_at.desc'));
            return request.json([
              if (name != null)
                {
                  'id': 's',
                  'name': name,
                  'updated_at': DateTime.now().toIso8601String(),
                },
            ], range: name == null ? '*/0' : '0-0/1');
          }
          expect(request.url.path, '/functions/v1/team-secrets');
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          writes.add(body);
          name = body['name'];
          return request.json({'id': 's'});
        },
      );
      await openTeams(tester);
      await tester.pumpAndSettle();
      await tap(tester, find.text('Second'));
      await closeTeams(tester);
      await tap(tester, find.text(t.secrets.management));
      expect(find.text(t.secrets.emptyTitle), findsOneWidget);
      await tap(tester, find.text(t.secrets.addTitle));
      expect(find.text(t.secrets.teamAccessHint), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, t.secrets.add),
            )
            .onPressed,
        isNull,
      );
      await tap(tester, find.text('Key'));
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      await tester.pumpAndSettle();
      await tap(tester, find.text('API_KEY'));
      await tap(tester, find.text('_'));
      await tap(tester, find.text(t.secrets.done));
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(find.text('API_KEY_'), findsOneWidget);
      final field = find.byType(TextField);
      expect(tester.widget<TextField>(field).obscureText, isTrue);
      await tester.enterText(field, 'fake');
      await tester.pump();
      await tap(tester, find.byTooltip(t.secrets.clear));
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      await tester.enterText(field, '  fake  ');
      await tester.pump();
      await submitSecret(tester, t.secrets.add);
      expect(writes.single, {
        'action': 'create',
        'team_id': 'b',
        'name': 'API_KEY_',
        'value': '  fake  ',
      });
      expect(find.text(t.secrets.today), findsOneWidget);

      await tap(tester, find.text('API_KEY_'));
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      expect(find.text(t.secrets.keepValue), findsOneWidget);
      expect(find.text(t.secrets.teamAccessHint), findsOneWidget);
      await tap(tester, find.text('API_KEY_'));
      await tap(tester, find.text('DEPLOY_TOKEN'));
      await tap(tester, find.text(t.secrets.done));
      expect(find.text(t.secrets.renameHint), findsOneWidget);
      await submitSecret(tester, t.secrets.save);
      expect(writes.last, {
        'action': 'update',
        'team_id': 'b',
        'id': 's',
        'name': 'DEPLOY_TOKEN',
      });

      await tap(tester, find.text('DEPLOY_TOKEN'));
      await tester.enterText(field, 'replacement');
      await tester.pump();
      expect(find.text(t.secrets.replaceValue), findsOneWidget);
      await tap(tester, find.byTooltip(t.secrets.clear));
      const replacement = '  日本語\r\nsecond line\n';
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async =>
            call.method == 'Clipboard.getData' ? {'text': replacement} : null,
      );
      await tester.showKeyboard(field);
      await tester.pump();
      await tap(tester, find.byIcon(Icons.content_paste));
      expect(tester.widget<TextField>(field).readOnly, isTrue);
      expect(tester.widget<TextField>(field).obscureText, isTrue);
      await submitSecret(tester, t.secrets.save);
      expect(writes.last, {
        'action': 'update',
        'team_id': 'b',
        'id': 's',
        'name': 'DEPLOY_TOKEN',
        'value': replacement,
      });

      await tap(tester, find.text('DEPLOY_TOKEN'));
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      await tap(tester, find.text(t.secrets.deleteSecret));
      await tap(tester, find.text(t.common.cancel));
      expect(writes, hasLength(3));
      await tap(tester, find.text(t.secrets.deleteSecret));
      await submitSecret(tester, t.team.confirmDeletion);
      expect(writes.last, {'action': 'delete', 'team_id': 'b', 'id': 's'});
      expect(find.text(t.secrets.emptyTitle), findsOneWidget);
    },
  );

  testWidgets(
    'A team limit lets the member correct the value without renaming the key',
    (tester) async {
      await pumpApp(
        tester,
        twoTeams,
        secrets: (request) => request.method == 'GET'
            ? request.json([], range: '*/0')
            : request.json({'error': 'team_limit'}, status: 409),
      );
      await tester.pumpAndSettle();
      await tap(tester, find.text(t.secrets.management));
      await tap(tester, find.text(t.secrets.addTitle));
      await tap(tester, find.text('Key'));
      await tap(tester, find.text('API_KEY'));
      await tap(tester, find.text(t.secrets.done));
      await tester.enterText(find.byType(TextField), 'test-only');
      await tester.pump();
      await submitSecret(tester, t.secrets.add);
      expect(find.text(t.secrets.teamLimit), findsOneWidget);
      expect(find.text(t.secrets.duplicateKey), findsNothing);
      await tester.enterText(find.byType(TextField), 'short');
      await tester.pump();
      final save = find.widgetWithText(FilledButton, t.secrets.add);
      expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
    },
  );

  testWidgets(
    'Secret editor handles duplicate keys without exposing server details',
    (tester) async {
      var attempts = 0;
      final client = await pumpApp(
        tester,
        twoTeams,
        secrets: (request) {
          if (request.method == 'GET') {
            return request.json([
              {
                'id': 's',
                'name': 'SENTRY_AUTH_TOKEN',
                'updated_at': '2026-12-30T00:00:00Z',
              },
            ], range: '0-0/1');
          }
          attempts++;
          return request.json({
            'error': 'duplicate_name',
            'details': 'sensitive details',
          }, status: 409);
        },
      );
      await tester.pumpAndSettle();
      await tap(tester, find.text(t.secrets.management));
      await tap(tester, find.text(t.secrets.addTitle));
      await tap(tester, find.text('Key'));
      await tester.enterText(find.byType(TextField), 'SENTRY_AUTH_TOKEN');
      await tester.pump();
      expect(find.text(t.secrets.duplicateKey), findsOneWidget);
      await tap(tester, find.text(t.secrets.done));
      expect(find.text(t.secrets.enterKey), findsOneWidget);
      expect(attempts, 0);
      await tap(tester, find.text('DEPLOY_TOKEN'));
      await tap(tester, find.text(t.secrets.done));
      await tester.enterText(find.byType(TextField), 'fake');
      await tester.pump();
      await submitSecret(tester, t.secrets.add);
      expect(attempts, 1);
      expect(find.text(t.secrets.duplicateKey), findsOneWidget);
      expect(find.textContaining('sensitive details'), findsNothing);
      await client.auth.signOut();
      await tester.pumpAndSettle();
      expect(find.text(t.secrets.addTitle), findsNothing);
      expect(find.text(t.settings.sendVerificationEmail), findsOneWidget);
    },
  );

  const linkedJob = 'dfda7c5b-64ef-4043-b966-d883ddbb4309';
  final checkUrl = Uri.parse(
    'https://dashboard.example.test/?build=$linkedJob',
  );
  testWidgets(
    'GitHub Check survives OTP and follows the newest step on mobile',
    (tester) async {
      var count = 1;
      final calls = <http.Request>[];
      final client = await pumpApp(
        tester,
        twoTeams,
        initialUri: checkUrl,
        signedIn: false,
        viewport: const Size(320, 568),
        builds: (request) {
          calls.add(request);
          final query = request.url.queryParameters;
          if (query['select'] == 'team_id') {
            return request.json([
              {'team_id': 'b'},
            ]);
          }
          if (request.url.path.endsWith('/build_jobs')) {
            return request.json({
              'id': linkedJob,
              'workflow_name': 'Linux',
              'status': count == 1 ? 'running' : 'succeeded',
              'created_at': '2026-12-30T05:42:21Z',
              'build_runs': {
                'build_steps': [
                  for (var i = 1; i <= count; i++)
                    {
                      'id': 's$i',
                      'position': i,
                      'status': 'succeeded',
                      'exit_code': 0,
                    },
                ],
              },
            });
          }
          return request.json([
            {
              'sequence': 1,
              'entries': [
                {'stream': 'stdout', 'text': query['step_id']},
              ],
            },
          ]);
        },
      );
      expect(calls, isEmpty);
      await tester.enterText(find.byType(TextField), _email);
      await tap(tester, find.text(t.settings.sendVerificationEmail));
      await tester.enterText(find.byType(TextField), '012345');
      await tap(tester, find.text(t.auth.verifyRegistration));
      expect(calls.first.url.queryParameters['id'], 'eq.$linkedJob');
      expect(calls.first.headers['Authorization'], 'Bearer test-session');
      expect(
        calls.skip(1).map((r) => r.url.queryParameters['team_id']),
        everyElement('eq.b'),
      );
      String logs() => tester
          .widget<SelectableText>(find.byType(SelectableText))
          .textSpan!
          .toPlainText();
      expect(logs(), 'eq.s1');
      count = 6;
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(logs(), 'eq.s6');
      expect(find.byType(SelectableText).hitTestable(), findsOneWidget);
      await client.auth.signOut();
      await tester.pumpAndSettle();
      expect(find.byType(SelectableText), findsNothing);
      expect(find.text(t.settings.sendVerificationEmail), findsOneWidget);
    },
  );

  const link = 'https://dashboard-openci--openci-pr-42-xy34z.web.app';
  Future<void> openHosting(
    WidgetTester tester,
    http.Response Function(http.Request) preview,
  ) async {
    await pumpApp(
      tester,
      twoTeams,
      initialUri: checkUrl,
      viewport: const Size(320, 568),
      builds: (request) {
        if (request.url.queryParameters['select'] == 'team_id') {
          return request.json([
            {'team_id': 'b'},
          ]);
        }
        if (request.url.path.endsWith('/build_preview')) {
          expect(jsonDecode(request.body), {'p_job_id': linkedJob});
          return preview(request);
        }
        return request.json({
          'id': linkedJob,
          'workflow_name': 'Hosting',
          'status': 'succeeded',
          'pull_request_number': 42,
          'created_at': '2026-12-30T05:42:21Z',
          'build_runs': [],
        });
      },
    );
    await tester.pumpAndSettle();
    expect(find.text('Hosting'), findsOneWidget);
  }

  testWidgets('A PR preview opens externally and disappears on expiry', (
    tester,
  ) async {
    final original = UrlLauncherPlatform.instance;
    addTearDown(() => UrlLauncherPlatform.instance = original);
    final launcher = _Launcher();
    UrlLauncherPlatform.instance = launcher;
    final expiry = DateTime.now().toUtc().add(const Duration(minutes: 5));
    await openHosting(
      tester,
      (request) => request.json({
        'url': link,
        'expiresAt': expiry.toIso8601String(),
      }),
    );
    expect(find.textContaining('有効期限'), findsOneWidget);
    await tap(tester, find.text(t.logs.openPreview));
    expect(launcher.url, link);
    await tester.pump(const Duration(minutes: 6));
    expect(find.text(t.logs.openPreview), findsNothing);
    expect(find.text('Hosting'), findsOneWidget);
  });

  for (final scenario in ['expired', 'unsafe', 'unavailable']) {
    testWidgets('Logs stay available with an $scenario preview', (
      tester,
    ) async {
      await openHosting(
        tester,
        (request) => switch (scenario) {
          'expired' => request.json({
            'url': link,
            'expiresAt': '2000-01-01T00:00:00Z',
          }),
          'unsafe' => request.json({
            'url': '$link.example.org',
            'expiresAt': '2100-01-01T00:00:00Z',
          }),
          _ => request.json({'message': 'Missing RPC'}, status: 404),
        },
      );
      expect(find.text(t.logs.openPreview), findsNothing);
      expect(find.text(t.logs.noSteps), findsOneWidget);
    });
  }

  testWidgets('A hidden build never requests steps or logs', (tester) async {
    var calls = 0;
    await pumpApp(
      tester,
      twoTeams,
      initialUri: checkUrl,
      builds: (request) {
        calls++;
        return request.json([]);
      },
    );
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(find.text(t.logs.jobNotFound), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text(t.githubApp.switchTeam), findsOneWidget);
  });

  testWidgets('Invalid GitHub links open settings without querying a job', (
    tester,
  ) async {
    await pumpApp(tester, twoTeams, initialUri: Uri.parse('/?build=not-a-job'));
    await tester.pumpAndSettle();
    expect(find.text(t.githubApp.switchTeam), findsOneWidget);
  });

  testWidgets(
    'Selected team can page step output, retry and cancel the new job',
    (tester) async {
      var cancelled = false;
      final job = {
        'id': 'before',
        'run_number': 7,
        'status': 'failed',
        'repository_full_name': 'org/service',
        'workflow_name': 'Linux test',
        'pull_request_number': 40,
        'head_sha': 'abcd1234' * 5,
        'branch': 'develop',
        'created_at': '2026-12-30T05:42:21Z',
        'build_runs': [
          {
            'build_steps': [
              {'id': 's', 'position': 1, 'status': 'failed', 'exit_code': 2},
            ],
          },
        ],
      };
      final calls = <String>[];
      await pumpApp(
        tester,
        twoTeams,
        viewport: const Size(320, 568),
        builds: (request) {
          final query = request.url.queryParameters;
          final path = request.url.path;
          if (path.contains('/rpc/')) {
            calls.add('$path ${jsonDecode(request.body)['p_job_id']}');
            if (path.endsWith('retry_build')) return request.json('after');
            cancelled = true;
            return request.json(true);
          }
          if (query['team_id'] != 'eq.b') throw StateError('Wrong team');
          if (path.endsWith('/build_jobs')) {
            return switch (query['id']) {
              null => request.json([job]),
              'eq.before' => request.json(job),
              'eq.after' => request.json({
                ...job,
                'id': 'after',
                'run_number': 8,
                'status': cancelled ? 'cancelled' : 'queued',
                'build_runs': [],
              }),
              _ => throw StateError('Unexpected ID'),
            };
          }
          if (query['step_id'] != 'eq.s') throw StateError('Wrong step');
          final older = query['sequence'] == 'lt.17';
          return request.json([
            for (final number in older ? [2, 1] : [18, 17])
              {
                'sequence': number,
                'entries': [
                  {'stream': 'stdout', 'text': 'out$number '},
                  {'stream': 'stderr', 'text': 'err$number '},
                ],
              },
          ]);
        },
      );
      await openTeams(tester);
      await tester.pumpAndSettle();
      await tap(tester, find.text('Second'));
      await closeTeams(tester);
      await tap(tester, find.text(t.logs.history));
      expect(
        find.textContaining('org/service · #40 · develop · abcd123'),
        findsOneWidget,
      );
      await tap(tester, find.textContaining('Linux test'));
      String logs() => tester
          .widget<SelectableText>(find.byType(SelectableText))
          .textSpan!
          .toPlainText();
      expect(logs(), 'out17 err17 out18 err18 ');
      await tap(tester, find.text(t.logs.older));
      expect(logs(), 'out1 err1 out2 err2 ');
      await tap(tester, find.text(t.logs.newer));
      expect(logs(), 'out17 err17 out18 err18 ');

      await tap(tester, find.text(t.logs.retryJob));
      expect(find.textContaining('#8'), findsOneWidget);
      expect(find.byType(SelectableText), findsNothing);
      await tap(tester, find.text(t.logs.cancelBuild));
      expect(find.textContaining(t.logs.cancelled), findsOneWidget);
      expect(calls, [
        '/rest/v1/rpc/retry_build before',
        '/rest/v1/rpc/cancel_build after',
      ]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Skipped jobs cannot be retried and signing out closes history', (
    tester,
  ) async {
    final client = await pumpApp(
      tester,
      twoTeams,
      builds: (request) {
        final job = {
          'id': 'skip',
          'status': 'skipped',
          'repository_full_name': 'org/service',
          'workflow_name': 'CLI',
          'created_at': '2026-12-30T05:42:21Z',
        };
        return request.json(
          request.url.queryParameters.containsKey('id') ? job : [job],
        );
      },
    );
    await tester.pumpAndSettle();
    await tap(tester, find.text(t.logs.history));
    await tap(tester, find.text('CLI'));
    expect(find.textContaining(t.logs.skipped), findsOneWidget);
    expect(find.text(t.logs.retryJob), findsNothing);
    expect(find.text(t.logs.cancelBuild), findsNothing);
    await client.auth.signOut();
    await tester.pumpAndSettle();
    expect(find.text('CLI'), findsNothing);
    expect(find.text(t.settings.sendVerificationEmail), findsOneWidget);
  });

  testWidgets(
    'GitHub uses the selected team and shows only its access warnings',
    (tester) async {
      await pumpApp(
        tester,
        twoTeams,
        repositories: (request) {
          if (request.url.queryParameters['team_id'] == 'eq.a') {
            return request.json([]);
          }
          return request.json([
            {
              'repository_id': 5,
              'installation_id': 7,
              'full_name': 'org/service',
              'default_branch': 'main',
              'needs_authorization': true,
            },
          ]);
        },
      );
      await tester.pumpAndSettle();
      await tap(tester, find.text(t.settings.connections));
      await tap(tester, find.text(t.githubApp.connect));
      expect(find.text('First'), findsOneWidget);
      await tap(tester, find.text(t.githubApp.switchTeam));
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 450));
      await tester.pumpAndSettle();
      await tap(tester, find.text('Second'));
      await closeTeams(tester);
      expect(find.text(t.githubApp.denied), findsOneWidget);
      expect(find.text(t.githubApp.connect), findsNothing);
      await tap(tester, find.text(t.githubApp.repoAccess));
      expect(find.text(t.githubApp.accessHelp), findsOneWidget);
    },
  );

  testWidgets(
    'Team changes discard late members and allow retrying a failed load',
    (tester) async {
      final first = Completer<void>();
      var attempts = 0;
      await pumpApp(
        tester,
        twoTeams,
        members: (request) async {
          if (jsonDecode(request.body)['p_team_id'] == 'a') {
            await first.future;
            return request.json([self, guest]);
          }
          if (attempts++ == 0) throw http.ClientException('offline');
          return request.json([self]);
        },
      );
      await openTeams(tester);
      await tester.pump();
      expect(find.text('Second'), findsOneWidget);
      await tap(tester, find.text('Second'));
      expect(find.text(t.team.memberLoadFailed), findsOneWidget);
      await tap(tester, find.text(t.common.retry));
      first.complete();
      await tester.pumpAndSettle();
      expect(find.text(_email), findsOneWidget);
      expect(find.text(guest['email']!), findsNothing);
      expect(find.byTooltip(t.team.removeMember), findsNothing);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 400));
      await tester.pumpAndSettle();
      await tap(tester, find.text('First'));
      expect(find.text(guest['email']!), findsOneWidget);
      await tap(tester, find.text('Second'));
      expect(find.text(guest['email']!), findsNothing);
    },
  );

  testWidgets(
    'Confirm before granting or removing access to the selected team',
    (tester) async {
      final writes = <http.Request>[];
      var joined = false;
      await pumpApp(
        tester,
        twoTeams,
        members: (request) async {
          if (request.url.path.endsWith('/list_team_members')) {
            return request.json([self, if (joined) guest]);
          }
          writes.add(request);
          joined = request.url.path.endsWith('/add_team_member');
          return http.Response('', 204, request: request);
        },
      );
      await openTeams(tester);
      await tester.pumpAndSettle();
      await tap(tester, find.text('Second').first);
      await tap(tester, find.text(t.common.invite));
      expect(find.text('Second'), findsOneWidget);
      final field = find.byType(TextField);
      await tester.enterText(field, 'bob@');
      await tap(tester, find.text(t.team.reviewInvite));
      expect(find.text(t.team.invalidAddress), findsOneWidget);
      await tester.enterText(field, ' Bob@Example.Test ');
      await tester.pumpAndSettle();
      await tap(tester, find.text(t.team.reviewInvite));
      expect(find.textContaining('bob@example.test\n'), findsOneWidget);
      await tap(tester, find.text(t.common.cancel));
      expect(writes, isEmpty);
      await tap(tester, find.text(t.team.reviewInvite));
      await tap(tester, find.text(t.team.addMember));
      expect(jsonDecode(writes.single.body), {
        'p_team_id': 'b',
        'p_email': 'bob@example.test',
      });
      expect(find.text(t.team.memberAdded), findsOneWidget);
      expect(find.text(guest['email']!), findsOneWidget);
      final remove = find.byTooltip(t.team.removeMember);
      await tap(tester, remove);
      expect(
        find.text(
          t.team.removeMemberConfirm(name: guest['email']!, teamName: 'Second'),
        ),
        findsOneWidget,
      );
      await tap(tester, find.text(t.common.cancel));
      expect(writes, hasLength(1));
      await tap(tester, remove);
      await tap(tester, find.text(t.common.delete));
      expect(writes, hasLength(2));
      expect(writes.last.url.path, '/rest/v1/rpc/remove_team_member');
      expect(jsonDecode(writes.last.body), {
        'p_team_id': 'b',
        'p_user_id': 'bob',
      });
      expect(find.text(t.team.removedSuccess), findsOneWidget);
      expect(find.text(guest['email']!), findsNothing);
      expect(remove, findsNothing);
      expect(find.text(_email), findsOneWidget);
    },
  );

  testWidgets(
    'Invite preserves the address, explains verification and returns to the list for duplicates',
    (tester) async {
      final failures = [
        'member_not_registered',
        'member_email_not_verified',
        'member_already_added',
      ];
      await pumpApp(
        tester,
        twoTeams,
        members: (request) async {
          if (request.url.path.endsWith('/list_team_members')) {
            return request.json([self, if (failures.isEmpty) guest]);
          }
          return request.json({
            'code': 'P0001',
            'message': failures.removeAt(0),
          }, status: 400);
        },
      );
      await openTeams(tester);
      await tester.pumpAndSettle();
      await tap(tester, find.text(t.common.invite));
      await tester.enterText(find.byType(TextField), guest['email']!);
      await tester.pumpAndSettle();
      await tap(tester, find.text(t.team.reviewInvite));
      await tap(tester, find.text(t.team.addMember));
      expect(find.text(t.team.unregisteredEmail), findsOneWidget);
      expect(find.text(t.team.registrationHint), findsOneWidget);
      expect(find.text(guest['email']!), findsOneWidget);
      await tap(tester, find.text(t.team.tryAgain));
      await tap(tester, find.text(t.team.addMember));
      expect(find.text(t.team.unverifiedEmail), findsOneWidget);
      expect(find.text(t.team.verificationHint), findsOneWidget);
      await tap(tester, find.text(t.team.tryAgain));
      await tap(tester, find.text(t.team.addMember));
      expect(find.text(t.team.alreadyMember), findsOneWidget);
      await tap(tester, find.text(t.team.backToMembers));
      expect(find.text(t.team.memberAdded), findsNothing);
      expect(find.text(guest['email']!), findsOneWidget);
      expect(find.text(t.team.management), findsOneWidget);
    },
  );

  testWidgets('Signing out dismisses member removal without sending a write', (
    tester,
  ) async {
    const email = 'long.address@members.example.test';
    final requests = <String>[];
    final client = await pumpApp(
      tester,
      twoTeams,
      viewport: const Size(320, 568),
      members: (request) async {
        requests.add(request.url.path);
        return request.json([
          self,
          {'user_id': 'bob', 'email': email},
        ]);
      },
    );
    await openTeams(tester);
    await tester.pumpAndSettle();
    await tap(tester, find.byTooltip(t.team.removeMember));
    expect(find.textContaining(email), findsNWidgets(2));
    await client.auth.signOut();
    await tester.pumpAndSettle();
    expect(find.textContaining(email), findsNothing);
    expect(find.text(t.settings.sendVerificationEmail), findsOneWidget);
    expect(requests, ['/rest/v1/rpc/list_team_members']);
  });

  testWidgets('Deletion requires confirmation and persists the next team', (
    tester,
  ) async {
    final writes = <http.Request>[];
    final pending = Completer<void>();
    Future<http.Response> respond(http.Request request) async {
      if (request.method == 'POST') {
        writes.add(request);
        await pending.future;
        return request.json(true);
      }
      if (writes.isEmpty) return twoTeams(request);
      return request.json([
        {'id': 'a', 'name': 'First'},
      ], range: '0-0/1');
    }

    await pumpApp(tester, respond);
    await openTeams(tester);
    await tester.pumpAndSettle();
    await tap(tester, find.text('Second'));
    final delete = find.text(t.team.deleteSelectedTeam);
    await tap(tester, delete);
    expect(
      find.text(t.team.deleteTeamWarning(teamName: 'Second')),
      findsOneWidget,
    );
    await tap(tester, find.text(t.common.cancel));
    expect(writes, isEmpty);
    expect(find.text('Second'), findsNWidgets(2));

    await tap(tester, delete);
    await tester.tap(find.text(t.team.confirmDeletion));
    await tester.pump();
    expect(writes.single.url.path, '/rest/v1/rpc/delete_team');
    expect(jsonDecode(writes.single.body), {'p_team_id': 'b'});
    expect(delete, findsNothing);
    pending.complete();
    await tester.pumpAndSettle();
    expect(find.text(t.team.teamDeleted), findsOneWidget);
    expect(find.text('Second'), findsNothing);
    expect(find.text('First'), findsNWidgets(2));

    // A different first row on relaunch must not override the saved choice.
    await pumpApp(
      tester,
      (request) async => request.json([
        {'id': '0', 'name': 'New'},
        {'id': 'a', 'name': 'First'},
      ], range: '0-1/2'),
    );
    await openTeams(tester);
    await tester.pumpAndSettle();
    expect(find.text('First'), findsNWidgets(2));
  });

  testWidgets('Last-team dialog offers creation without requesting deletion', (
    tester,
  ) async {
    final requests = <http.Request>[];
    await pumpApp(tester, (request) async {
      requests.add(request);
      return request.json([
        {'id': 'a', 'name': 'Only'},
      ], range: '0-0/1');
    });
    await openTeams(tester);
    await tester.pumpAndSettle();
    final delete = find.text(t.team.deleteSelectedTeam);
    await tap(tester, delete);
    expect(find.text(t.team.cannotDeleteLastTeam), findsOneWidget);
    expect(find.text(t.team.confirmDeletion), findsNothing);
    await tap(tester, find.text(t.common.close));
    expect(find.text('Only'), findsNWidgets(2));
    await tap(tester, delete);
    await tap(
      tester,
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(t.team.newTeam),
      ),
    );
    expect(find.text(t.team.newTeamTitle), findsOneWidget);
    expect(requests.single.method, 'GET');
  });

  testWidgets('A stale team list cannot bypass the last-team restriction', (
    tester,
  ) async {
    var attempted = false;
    await pumpApp(tester, (request) async {
      if (request.method == 'POST') {
        attempted = true;
        return request.json(false);
      }
      if (!attempted) return twoTeams(request);
      return request.json([
        {'id': 'a', 'name': 'First'},
      ], range: '0-0/1');
    });
    await openTeams(tester);
    await tester.pumpAndSettle();
    await tap(tester, find.text(t.team.deleteSelectedTeam));
    await tap(tester, find.text(t.team.confirmDeletion));
    expect(find.text(t.team.lastTeamTitle), findsOneWidget);
    await tap(tester, find.text(t.common.close));
    expect(find.text('Second'), findsNothing);
    expect(find.text('First'), findsNWidgets(2));
    expect(find.text(t.team.teamDeleted), findsNothing);
  });

  testWidgets(
    'Losing access during deletion refreshes without reporting success',
    (tester) async {
      var revoked = false;
      await pumpApp(tester, (request) async {
        if (request.method == 'POST') {
          revoked = true;
          return request.json({
            'code': '42501',
            'message': 'denied',
          }, status: 403);
        }
        if (!revoked) return twoTeams(request);
        return request.json([
          {'id': 'b', 'name': 'Second'},
        ], range: '0-0/1');
      });
      await openTeams(tester);
      await tester.pumpAndSettle();
      await tap(tester, find.text(t.team.deleteSelectedTeam));
      await tap(tester, find.text(t.team.confirmDeletion));
      expect(find.text(t.team.accessDenied), findsOneWidget);
      expect(find.text(t.team.teamDeleted), findsNothing);
      expect(find.text('First'), findsNothing);
      expect(find.text('Second'), findsNWidgets(2));
    },
  );

  testWidgets('Editing targets the selected team and reports lost access', (
    tester,
  ) async {
    late http.Request update;
    await pumpApp(tester, (request) async {
      if (request.method == 'PATCH') {
        update = request;
        return request.json([]);
      }
      return request.json([
        {'id': 'a', 'name': 'First'},
        {'id': 'b', 'name': 'Second'},
      ], range: '0-1/2');
    });
    await openTeams(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Second'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.team.teamName));
    await tester.pumpAndSettle();
    expect(find.text('Second'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), 'New name');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(update.url.queryParameters['id'], 'eq.b');
    expect(find.text(t.team.accessDenied), findsOneWidget);
    expect(find.text(t.team.nameChanged), findsNothing);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('Second'), findsNWidgets(2));
  });

  testWidgets('Signing out closes the editor and discards its draft', (
    tester,
  ) async {
    final client = await pumpApp(
      tester,
      (request) async => request.json([
        {'id': 'a', 'name': 'First'},
      ], range: '0-0/1'),
    );
    await openTeams(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(t.team.editName));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'Private draft');
    await client.auth.signOut();
    await tester.pumpAndSettle();
    expect(find.text('Private draft'), findsNothing);
    expect(find.text(t.settings.sendVerificationEmail), findsOneWidget);
  });
}
