import 'dart:async';

import 'package:dashboard/app_strings.dart';
import 'package:dashboard/dashboard_theme.dart';
import 'package:dashboard/github/github_app_api.dart';
import 'package:dashboard/github/github_app_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const appRepo = (
  name: 'openci-org/openci',
  branch: 'develop',
  repositoryId: 7,
  installationId: 1,
  host: null,
  needsAuthorization: false,
);
const mobileRepo = (
  name: 'openci-org/mobile',
  branch: 'develop',
  repositoryId: 8,
  installationId: 1,
  host: null,
  needsAuthorization: false,
);
const choices = (reference: 'session', repositories: [appRepo, mobileRepo]);

class TestGitHub implements GitHubAppApi {
  final saved = <GitHubRepository>[];
  final consents = <bool>[];
  final cancelled = <String>[];
  final requests = <int?>[];
  GitHubSelection? result = choices;
  Completer<GitHubSelection?>? pending;
  int settingsOpened = 0;

  @override
  Future<GitHubSelection?> authenticate({int? renewId}) async {
    requests.add(renewId);
    return pending?.future ?? Future.value(result);
  }

  @override
  Future<void> cancel(String reference) async => cancelled.add(reference);
  @override
  Future<GitHubRepository> confirm(
    String reference,
    GitHubRepository repo, {
    required bool ciConsent,
  }) async {
    if (reference != 'session') throw StateError('Invalid reference');
    saved.add(repo);
    consents.add(ciConsent);
    return repo;
  }

  @override
  Future<GitHubSelection> refresh(String reference) async => choices;
  @override
  Future<List<GitHubRepository>> connected() async => saved;
  @override
  Future<bool> settings() async {
    settingsOpened++;
    return true;
  }
}

Widget githubTestApp(TestGitHub api, {GitHubRepository? repository}) {
  LocaleSettings.setLocaleSync(AppLocale.ja);
  return TranslationProvider(
    child: MaterialApp(
      theme: dashboardTheme(),
      debugShowCheckedModeBanner: false,
      locale: AppLocale.ja.flutterLocale,
      supportedLocales: AppLocaleUtils.supportedLocales,
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: GitHubAppPage(
        api: api,
        team: (id: 'team', name: 'Haru のチーム'),
        repository: repository,
      ),
    ),
  );
}

void main() {
  late TestGitHub api;

  Future<void> pump(
    WidgetTester tester, {
    GitHubRepository? repo,
    Size size = const Size(390, 844),
  }) async {
    api = TestGitHub();
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(githubTestApp(api, repository: repo));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String label) async {
    final finder = find.text(label);
    if (finder.evaluate().isEmpty) await tester.scrollUntilVisible(finder, 160);
    await tester.ensureVisible(finder);
    await tester.pump();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'permissions, selection and management only save the chosen repository',
    (tester) async {
      await pump(tester);
      expect(find.text('Haru のチーム'), findsOneWidget);
      await tap(tester, '1 / 4');
      expect(find.text('初回セットアップ'), findsOneWidget);
      await tester.tap(find.text('GitHubと連携').last);
      await tester.pumpAndSettle();
      await tap(tester, '必要なアクセス権を確認');
      expect(find.text('コードの書き込み'), findsOneWidget);
      await tap(tester, 'GitHubで認証する');
      expect(find.text('2 / 4'), findsOneWidget);
      expect(api.saved, isEmpty);
      await tap(tester, mobileRepo.name);
      expect(find.textContaining('チームの共有 Secrets'), findsOneWidget);
      await tap(tester, '連携して CI を許可');
      expect(api.consents, [true]);
      expect(api.saved, [mobileRepo]);
      await tap(tester, '連携の管理を開く');
      expect(find.text(mobileRepo.name), findsOneWidget);
      await tap(tester, '別のリポジトリを連携');
      expect(api.requests, [null, null]);
    },
  );

  testWidgets('canceling ignores a late OAuth result and allows retry', (
    tester,
  ) async {
    await pump(tester);
    final pending = api.pending = Completer();
    await tester.tap(find.text('GitHubで認証する'));
    await tester.pump();
    expect(find.text('GitHubで認証中'), findsOneWidget);
    await tap(tester, '認証をキャンセル');
    pending.complete(choices);
    await tester.pumpAndSettle();
    expect(api.cancelled, ['session']);
    expect(api.saved, isEmpty);
    expect(find.text('認証をキャンセルしました'), findsOneWidget);
    api.pending = null;
    await tap(tester, 'もう一度GitHubで認証する');
    expect(find.text(appRepo.name), findsOneWidget);
  });

  testWidgets('renewal keeps the same repository and requires confirmation', (
    tester,
  ) async {
    await pump(tester, repo: appRepo);
    await tap(tester, '連携を更新');
    expect(api.requests, [appRepo.repositoryId]);
    expect(find.text('連携を更新しますか？'), findsOneWidget);
    await tap(tester, 'キャンセル');
    expect(api.saved, isEmpty);
    expect(api.cancelled, ['session']);
    await tap(tester, 'アクセス権を変更');
    expect(api.settingsOpened, 1);
    await tap(tester, '再認証して変更を反映');
    expect(api.saved, isEmpty);
    await tap(tester, '連携を更新');
    expect(find.text('連携を更新しました'), findsOneWidget);
    expect(api.saved, [appRepo]);
    expect(api.consents, [false]);
    await tap(tester, '連携の管理に戻る');
    expect(find.text(appRepo.name), findsOneWidget);
  });

  testWidgets('renewal cannot substitute another repository', (tester) async {
    await pump(tester, repo: mobileRepo);
    await tap(tester, '連携を更新');
    expect(find.text('アクセスできないとき'), findsOneWidget);
    expect(api.saved, isEmpty);
    expect(api.cancelled, ['session']);
    await tap(tester, 'GitHub App の設定を開く');
    expect(api.settingsOpened, 1);
    await tap(tester, 'キャンセル');
    expect(find.text('アクセスできないとき'), findsOneWidget);
  });

  testWidgets('empty results can be refreshed on a narrow display', (
    tester,
  ) async {
    await pump(tester, size: const Size(320, 560));
    api.result = (reference: 'session', repositories: []);
    await tap(tester, 'GitHubで認証する');
    await tap(tester, 'リポジトリが見つからないとき');
    await tap(tester, '一覧を更新');
    expect(find.text(mobileRepo.name), findsOneWidget);
  });

  testWidgets(
    'Switch team closes GitHub setup before opening team management',
    (
      tester,
    ) async {
      final api = TestGitHub();
      var switched = false;
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            theme: dashboardTheme(),
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => GitHubAppPage(
                      api: api,
                      team: (id: 'a', name: 'First'),
                      onSwitchTeam: () {
                        expect(ModalRoute.of(context)!.isCurrent, isTrue);
                        switched = true;
                      },
                    ),
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tap(tester, 'Open');
      await tap(tester, 'チームの管理・切り替え');
      expect(switched, isTrue);
      expect(api.requests, isEmpty);
      expect(find.byType(GitHubAppPage), findsNothing);
    },
  );
}
