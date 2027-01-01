import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

const _now = '2027-01-07T01:00:00Z';

Map<String, Object> _snapshot() => {
  'now': _now,
  'runs': [
    for (final (id, repo, status) in [
      ('Haru', 'openci-org/openci', 'failed'),
      ('Mio', 'mobile-lab/client', 'timed_out'),
      ('Kei', 'nagi-tools/runner', 'succeeded'),
    ])
      {
        'id': id,
        'teamId': id,
        'jobId': id,
        'step': 2,
        'attempt': 2,
        'team': '$id のチーム',
        'name': id,
        'repository': repo,
        'workflow': 'E2Eテスト',
        'number': 249,
        'status': status,
        'time': _now,
        'contacted': false,
      },
  ],
  'users': [
    for (final stage in ['github', 'complete'])
      {
        'id': stage,
        'name': 'Ren',
        'email': 'ren@example.test',
        'registeredAt': '2027-01-05T01:00:00Z',
        'progressAt': '2027-01-06T01:00:00Z',
        'stage': stage,
        'contacted': false,
      },
  ],
  'usage': [],
  'preferences': {
    'firstCi': true,
    'streak': true,
    'every': false,
    'recovered': true,
  },
  'unverified': 3,
  'unverifiedStale': 1,
};

typedef LoadDashboard = Map<String, Object> Function(http.Request);

void adminDashboardScenarios(
  Future<void> Function(WidgetTester, Size, LoadDashboard) pump,
) {
  testWidgets('Notification switches persist the complete preference set', (
    tester,
  ) async {
    final requests = <http.Request>[];
    await pump(tester, const Size(390, 844), (request) {
      requests.add(request);
      return _snapshot();
    });
    await tester.pumpAndSettle();
    await tester.tap(find.text('運営管理'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('通知設定'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('失敗するたびに通知'));
    await tester.pumpAndSettle();
    expect(requests.last.url.path, '/rest/v1/rpc/admin_set_notifications');
    expect(jsonDecode(requests.last.body), {
      'p_first_ci': true,
      'p_streak': true,
      'p_every': true,
      'p_recovered': true,
    });
  });

  testWidgets(
    'Reset requires confirmation and sends the displayed balance inputs',
    (tester) async {
      final writes = <http.Request>[];
      await pump(tester, const Size(390, 844), (request) {
        if (request.url.path.endsWith('/admin_reset_usage')) {
          writes.add(request);
        }
        return _snapshot()
          ..['usage'] = [
            {
              'teamId': 'team-a',
              'team': 'Example team',
              'members': 2,
              'macos': 10,
              'linux': 16,
              'amount': writes.isEmpty ? 11.6 : 0.6,
              'credit': writes.isEmpty ? 0 : 11,
              'breakdown': [
                {'repository': 'example/app', 'macos': 10, 'linux': 16},
              ],
            },
          ];
      });
      await tester.pumpAndSettle();
      for (final text in [
        '運営管理',
        'チーム別の利用状況',
        'Example team',
        '利用分をリセット',
        'キャンセル',
      ]) {
        await tester.tap(find.text(text).last);
        await tester.pumpAndSettle();
      }
      expect(writes, isEmpty);
      await tester.tap(find.text('利用分をリセット'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('リセットする'));
      await tester.pumpAndSettle();
      expect(jsonDecode(writes.single.body), {
        'p_team_id': 'team-a',
        'p_month': '2027-01-01',
        'p_linux': 16,
        'p_macos': 10,
        'p_credit': 0,
      });
      expect(find.text('0.6円'), findsOneWidget);
      expect(find.text('利用分をリセット'), findsNothing);
    },
  );

  for (final size in const [Size(320, 700), Size(390, 844), Size(1000, 900)]) {
    testWidgets('Admin opens and filters the dashboard at $size', (
      tester,
    ) async {
      Future<void> tap(String text) async {
        await tester.tap(find.text(text));
        await tester.pumpAndSettle();
      }

      final requests = <http.Request>[];
      await pump(tester, size, (request) {
        requests.add(request);
        return _snapshot();
      });
      await tester.pumpAndSettle();
      expect(requests, isEmpty);
      await tap('運営管理');
      expect(requests.single.headers['Authorization'], 'Bearer test-session');
      expect(find.text('管理ダッシュボード'), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
      expect(find.text('未実行 1人'), findsOneWidget);

      await tap('失敗');
      expect(find.text('openci-org/openci'), findsOneWidget);
      expect(find.text('mobile-lab/client'), findsOneWidget);
      expect(find.text('nagi-tools/runner'), findsNothing);
      await tap('openci-org/openci');
      expect(find.text('再実行 1回目'), findsOneWidget);
      expect(find.text('連絡先を特定できません'), findsOneWidget);
      await tester.tap(find.byType(BackButton).last);
      await tester.pumpAndSettle();
      await tap('概要');
      await tap('成功');
      expect(find.text('nagi-tools/runner'), findsOneWidget);
      expect(find.text('openci-org/openci'), findsNothing);
      await tap('初回CI');
      expect(find.text('50%'), findsOneWidget);
      expect(find.text('24時間以上進展なし  1'), findsOneWidget);
      await tap('フォロー');
      expect(find.text('未連絡'), findsOneWidget);
      await tap('実行履歴');
      expect(find.text('nagi-tools/runner'), findsOneWidget);
      expect(find.text('openci-org/openci'), findsOneWidget);
      expect(requests, hasLength(1));
    });
  }
}
