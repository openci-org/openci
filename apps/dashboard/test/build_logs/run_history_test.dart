import 'package:dashboard/app_strings.dart';
import 'package:dashboard/build_logs/supabase_builds.dart';
import 'package:dashboard/build_logs/supabase_builds_page.dart';
import 'package:dashboard/dashboard_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Builds implements SupabaseBuilds {
  final jobs = [
    for (final (number, name, status) in [
      (250, 'iOSビルド', 'queued'),
      (249, 'E2Eテスト', 'failed'),
      (248, 'テスター配布', 'succeeded'),
    ])
      BuildJob({
        'id': '$number',
        'status': status,
        'workflow_name': name,
        'repository_full_name': 'org/service',
        'branch': 'develop',
        'head_sha': 'abcd1234',
        'run_number': number,
        'created_at': '2026-12-30T05:42:21Z',
        if (status != 'queued') 'finished_at': '2026-12-30T05:48:33Z',
      }),
  ];
  final requests = <String>[];

  @override
  Stream<List<BuildJob>> recent() => Stream.value(jobs);

  @override
  Stream<BuildDetail> detail(String id) => Stream.value((
    job: jobs.singleWhere((job) => job.id == id),
    steps: [
      for (final position in [1, 2])
        (
          id: 'step-$position',
          position: position,
          status: position == 1 ? 'succeeded' : 'failed',
          exitCode: position == 1 ? 0 : 1,
          started: null,
          finished: null,
        ),
    ],
  ));

  @override
  Stream<LogPage> logs(BuildStep step, {int? before}) {
    requests.add(step.id);
    return Stream.value((
      before: null,
      entries: [
        {'stream': 'stdout', 'text': '${step.id}\nflut'},
        {'stream': 'stdout', 'text': 'ter test\n'},
        {'stream': 'stderr', 'text': 'Failed\n'},
      ],
    ));
  }

  @override
  Future<BuildPreview?> preview(String id) async => null;
  @override
  Future<bool> cancel(String id) => throw UnimplementedError();
  @override
  Future<String> retry(String id) => throw UnimplementedError();
}

Future<void> _pump(WidgetTester tester, Widget home, Size size) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    TranslationProvider(
      child: MaterialApp(theme: dashboardTheme(), home: home),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  final t = AppLocale.ja.translations.logs;

  testWidgets(
    'History separates active runs and the latest result from earlier runs',
    (tester) async {
      final api = _Builds();
      var usage = false;
      await _pump(
        tester,
        SupabaseBuildsPage(
          api: api,
          teamName: 'Team',
          embedded: true,
          onUsage: () => usage = true,
        ),
        const Size(390, 844),
      );
      expect(find.text('org/service · develop'), findsOneWidget);
      expect(find.textContaining('6分12秒'), findsNWidgets(2));
      expect(tester.getTopLeft(find.text(t.recent)).dx, 20);
      final earlier = tester.getTopLeft(find.text(t.earlier)).dy;
      expect(
        tester.getTopLeft(find.textContaining('#249')).dy,
        lessThan(earlier),
      );
      expect(
        tester.getTopLeft(find.textContaining('#248')).dy,
        greaterThan(earlier),
      );
      await tester.tap(find.text(t.usage));
      expect(usage, isTrue);
      await tester.tap(find.textContaining('#249'));
      await tester.pumpAndSettle();
      expect(api.requests, ['step-2']);
      expect(find.textContaining('#249'), findsOneWidget);
      await tester.tap(find.text(t.expandAll));
      await tester.pumpAndSettle();
      expect(find.byType(SelectableText), findsNWidgets(2));
      await tester.tap(find.text(t.collapseAll));
      await tester.pumpAndSettle();
      expect(find.byType(SelectableText), findsNothing);
    },
  );

  testWidgets(
    'Flow links open the requested step and search fragment-spanning output in full screen',
    (tester) async {
      final api = _Builds();
      await _pump(
        tester,
        SupabaseBuildDetailPage(
          api: api,
          jobId: '249',
          initialStepId: 'step-1',
        ),
        const Size(320, 568),
      );
      String output() => tester
          .widget<SelectableText>(find.byType(SelectableText))
          .textSpan!
          .toPlainText();
      expect(output(), 'step-1\nflutter test\nFailed\n');
      await tester.tap(find.text(t.expand));
      await tester.pumpAndSettle();
      expect(find.textContaining('#249'), findsOneWidget);
      await tester.tap(find.byTooltip(t.search));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Flutter');
      await tester.pumpAndSettle();
      expect(output(), 'flutter test\n');
      await tester.enterText(find.byType(TextField), 'invalid');
      await tester.pumpAndSettle();
      expect(find.text(t.noMatches), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(output(), 'step-1\nflutter test\nFailed\n');
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.text(t.expand), findsOneWidget);
      expect(api.requests.toSet(), {'step-1'});
    },
  );
}
