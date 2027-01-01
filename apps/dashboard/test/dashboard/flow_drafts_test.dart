import 'dart:convert';

import 'package:dashboard/dashboard/flow_drafts.dart';
import 'package:dashboard/dashboard/flow_spec.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  final spec = FlowSpec(
    name: 'Flutter CI',
    branch: 'main',
    push: [FlowStep.format],
    pullRequest: [FlowStep.test, FlowStep.analyze],
  );
  const path = 'genuineci/apps/dashboard/ci.dart';
  final draft = FlowDraft(
    id: 'draft-a',
    repositoryId: 7,
    version: 2,
    path: path,
    spec: spec,
  );
  Map<String, dynamic> row(String id) => {
    'id': id,
    'repository_id': 7,
    'path': path,
    'version': 2,
    'spec': spec.toJson(),
  };

  test('only editable workflow paths are allowed', () {
    expect(FlowDrafts.validPath(path), isTrue);
    expect(FlowDrafts.validPath('openci/ci-v1.2.dart'), isTrue);
    for (final invalid in [
      'other/ci.dart',
      'openci/../ci.dart',
      'openci/lib/ci.dart',
      'genuineci/tool/ci.dart',
      'genuineci/generated/ci.dart',
      'openci/test/ci.dart',
      'openci/.hidden.dart',
      'openci/%2e%2e/file.dart',
      'openci//a.dart',
      r'openci/ci$var.dart',
      'openci/a.dart\n',
      'openci/ci.sh',
      'openci/${'a' * 250}.dart',
    ]) {
      expect(FlowDrafts.validPath(invalid), isFalse, reason: invalid);
    }
  });

  late SupabaseClient client;
  late FlowDrafts drafts;
  late Future<http.Response> Function(http.Request) respond;
  http.Response json(
    http.Request request,
    Object data, {
    int status = 200,
    String? range,
  }) => http.Response(
    jsonEncode(data),
    status,
    request: request,
    headers: {'content-type': 'application/json', 'content-range': ?range},
  );

  setUp(() async {
    respond = (request) async => fail('Unexpected request to ${request.url}');
    client = SupabaseClient(
      'https://dashboard.example.test',
      'test-key',
      authOptions: const AuthClientOptions(
        authFlowType: AuthFlowType.implicit,
        autoRefreshToken: false,
      ),
      httpClient: MockClient((request) async {
        if (request.url.path == '/auth/v1/verify') {
          return json(request, {
            'access_token': 'test-session',
            'refresh_token': 'test-refresh',
            'token_type': 'bearer',
            'user': {'id': 'alice'},
          });
        }
        if (request.url.path == '/auth/v1/logout') return json(request, {});
        expect(request.headers['authorization'], 'Bearer test-session');
        return respond(request);
      }),
    );
    addTearDown(client.dispose);
    await client.auth.verifyOTP(
      email: 'alice@example.test',
      token: '123456',
      type: OtpType.email,
    );
    drafts = FlowDrafts(client, 'team');
  });

  test(
    'lists only the active team across PostgREST pages in ID order',
    () async {
      var calls = 0;
      respond = (request) async {
        expect(request.url.path, '/rest/v1/flow_drafts');
        expect(request.method, 'GET');
        expect(request.url.queryParameters, {
          'select': 'id,repository_id,version,path,spec',
          'team_id': 'eq.team',
          'order': 'id.asc.nullslast',
          if (calls != 0) 'id': 'gt.draft-a',
        });
        calls++;
        return calls == 1
            ? json(request, [row('draft-a')], range: '0-0/2')
            : json(request, [row('draft-b')], range: '0-0/1');
      };
      final rows = await drafts.list();
      expect(rows.map((draft) => draft.id), ['draft-a', 'draft-b']);
      expect(rows.first.spec.toJson(), spec.toJson());
      expect(rows.first.version, 2);
      expect(calls, 2);
    },
  );

  test(
    'only sends structured choices, with original version on edits and deletes',
    () async {
      final calls = <Map<String, dynamic>>[];
      respond = (request) async {
        expect(request.method, 'POST');
        calls.add(jsonDecode(request.body) as Map<String, dynamic>);
        if (calls.length == 3) {
          expect(request.url.path, '/rest/v1/rpc/delete_flow_draft');
          return http.Response('', 204, request: request);
        }
        expect(request.url.path, '/rest/v1/rpc/save_flow_draft');
        return json(request, {...row('draft-a'), 'version': calls.length});
      };
      final created = await drafts.save(
        repositoryId: 7,
        path: path,
        spec: spec,
      );
      final updated = await drafts.save(
        original: created,
        repositoryId: 7,
        path: path,
        spec: spec,
      );
      await drafts.delete(updated);
      const scope = {'p_team_id': 'team', 'p_repository_id': 7};
      final values = {'p_path': path, 'p_spec': spec.toJson()};
      expect(calls, [
        {...scope, ...values, 'p_id': null, 'p_version': null},
        {...scope, ...values, 'p_id': 'draft-a', 'p_version': 1},
        {...scope, 'p_id': 'draft-a', 'p_version': 2},
      ]);
    },
  );

  test('concurrent changes and duplicate paths surface as conflicts', () async {
    respond = (request) async => json(request, {
      'code': 'PT409',
      'message': 'flow_draft_conflict',
    }, status: 409);
    final conflict = throwsA(isA<FlowDraftConflict>());
    await expectLater(
      drafts.save(repositoryId: 7, path: path, spec: spec),
      conflict,
    );
    await expectLater(drafts.delete(draft), conflict);
  });

  test('rejects invalid paths and repository changes before writing', () async {
    await expectLater(
      drafts.save(repositoryId: 7, path: '../app.dart', spec: spec),
      throwsFormatException,
    );
    await expectLater(
      drafts.save(original: draft, repositoryId: 8, path: path, spec: spec),
      throwsA(isA<FlowDraftConflict>()),
    );
  });

  test(
    'discard in-flight responses after sign-out and deny further writes',
    () async {
      respond = (request) async {
        await client.auth.signOut();
        return json(request, [row('draft-a')], range: '0-0/1');
      };
      final denied = throwsA(isA<AuthSessionMissingException>());
      await expectLater(drafts.list(), denied);
      await expectLater(drafts.delete(draft), denied);
    },
  );
}
