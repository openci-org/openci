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

  Future<SupabaseClient> pumpApp(
    WidgetTester tester,
    Future<http.Response> Function(http.Request) teams, {
    String host = 'first.example.test',
    String userId = 'alice',
    Future<http.Response> Function(http.Request)? members,
    http.Response Function(http.Request)? repositories,
    http.Response Function(http.Request)? builds,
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
              'user': {'id': userId, 'email': _email},
            }),
            '/rest/v1/build_jobs' ||
            '/rest/v1/build_log_chunks' ||
            '/rest/v1/rpc/retry_build' ||
            '/rest/v1/rpc/cancel_build' => builds!(request),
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
        child: TranslationProvider(child: Root(supabase: client)),
      ),
    );
    await tester.pump();
    return client;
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
    expect(find.text('Current team'), findsNWidgets(2));
    expect(container.read(firebaseAuthProvider.exists), isFalse);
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
      await tester.pumpAndSettle();
      await tester.tap(find.text('Second'));
      await tester.pumpAndSettle();
      expect(find.text('Second'), findsNWidgets(2));

      await pumpApp(tester, respond, userId: 'bob');
      await tester.pumpAndSettle();
      expect(find.text('First'), findsNWidgets(2));
      await pumpApp(tester, respond, host: 'second.example.test');
      await tester.pumpAndSettle();
      expect(find.text('First'), findsNWidgets(2));
      await pumpApp(tester, respond);
      await tester.pumpAndSettle();
      expect(find.text('Second'), findsNWidgets(2));

      includeSecond = false;
      await tester.tap(find.byTooltip(t.common.reload));
      await tester.pumpAndSettle();
      expect(find.text('Second'), findsNothing);
      expect(find.text('First'), findsNWidgets(2));
      includeSecond = true;
      await pumpApp(tester, respond);
      await tester.pumpAndSettle();
      expect(find.text('First'), findsNWidgets(2));
    },
  );

  Future<http.Response> twoTeams(http.Request request) async => request.json([
    {'id': 'a', 'name': 'First'},
    {'id': 'b', 'name': 'Second'},
  ], range: '0-1/2');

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

  testWidgets(
    'Selected team can page step output, retry and cancel the new job',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 568);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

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
      await tester.pumpAndSettle();
      await tap(tester, find.text('Second'));
      await tap(tester, find.text(t.logs.builds));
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
    await tap(tester, find.text(t.logs.builds));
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
      await tap(tester, find.text(t.githubApp.connect));
      expect(find.text('First'), findsOneWidget);
      await tap(tester, find.text(t.githubApp.switchTeam));
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 450));
      await tester.pumpAndSettle();
      await tap(tester, find.text('Second'));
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
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const email = 'long.address@members.example.test';
    final requests = <String>[];
    final client = await pumpApp(
      tester,
      twoTeams,
      members: (request) async {
        requests.add(request.url.path);
        return request.json([
          self,
          {'user_id': 'bob', 'email': email},
        ]);
      },
    );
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
