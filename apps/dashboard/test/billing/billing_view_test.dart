import 'package:dashboard/app_strings.dart';
import 'package:dashboard/billing/billing_status.dart';
import 'package:dashboard/billing/billing_view.dart';
import 'package:dashboard/dashboard_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const summary = BillingMonthlyUsage(
    month: '2026-11',
    billableMinutes: '1234',
    amountJpyTaxIncluded: '876',
    nextInvoiceDate: '2026-12-01',
  );

  Future<void> show(
    WidgetTester tester, {
    bool pending = false,
    bool canManage = true,
    bool enabled = true,
    bool canStart = false,
    String blockReason = 'payment_required',
    bool returned = false,
    CardSetupStatus card = CardSetupStatus.unregistered,
    BillingMonthlyUsage? usage,
    bool unavailable = false,
    VoidCallback? setup,
    VoidCallback? portal,
    VoidCallback? reload,
  }) => tester.pumpWidget(
    TranslationProvider(
      child: MaterialApp(
        theme: dashboardTheme(),
        locale: AppLocale.ja.flutterLocale,
        supportedLocales: AppLocaleUtils.supportedLocales,
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 640,
              child: BillingView(
                teamName: 'チームA',
                status: BillingStatus(
                  billingEnabled: enabled,
                  canStartCi: canStart,
                  blockReason: blockReason,
                  canManageBilling: canManage,
                  cardSetupStatus: card,
                  monthlyUsage: usage,
                  monthlyUsageUnavailable: unavailable,
                ),
                pending: pending,
                returnedFromStripe: returned,
                onPortal: portal ?? () {},
                onSetupCard: setup ?? () {},
                onReload: reload ?? () {},
              ),
            ),
          ),
        ),
      ),
    ),
  );

  testWidgets('usage and charge details show the server totals', (
    tester,
  ) async {
    await show(tester, usage: summary, canStart: true);
    expect(find.text('2026年11月'), findsOneWidget);
    expect(find.text('876円'), findsOneWidget);
    expect(find.text('1234分'), findsOneWidget);
    expect(find.text('次回請求予定日 2026/12/01（日本時間）'), findsOneWidget);
    await tester.tap(find.text('料金の内訳'));
    await tester.pumpAndSettle();
    expect(find.text('利用時間 1234分'), findsOneWidget);
    expect(find.text('税込見込額 876円'), findsOneWidget);
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
  });

  testWidgets('unavailable usage does not appear as a zero estimate', (
    tester,
  ) async {
    await show(tester, unavailable: true);
    expect(find.textContaining('今月の利用額を取得できませんでした'), findsOneWidget);
    expect(find.text('0円'), findsNothing);
    expect(find.text('料金の内訳'), findsNothing);
  });

  testWidgets('card setup requires the team consent action', (tester) async {
    var setups = 0;
    await show(tester, setup: () => setups++);
    for (final action in ['キャンセル', '同意してStripeへ']) {
      await tester.tap(find.text('支払い方法を登録'));
      await tester.pumpAndSettle();
      expect(find.textContaining('チーム「チームA」'), findsOneWidget);
      expect(setups, 0);
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
    }
    expect(setups, 1);
  });

  testWidgets('offers card registration and hides legacy plan purchases', (
    tester,
  ) async {
    await show(tester);
    expect(find.text('支払い方法を登録'), findsOneWidget);
    expect(find.text('Lightを選ぶ'), findsNothing);
    expect(find.text('Proを選ぶ'), findsNothing);
  });

  testWidgets('registered cards expose one management action', (
    tester,
  ) async {
    var managed = 0;
    await show(
      tester,
      canStart: true,
      card: CardSetupStatus.registered,
      portal: () => managed++,
    );
    expect(find.text('後払い用のカードは登録済みです。'), findsOneWidget);
    expect(find.text('CIを利用できます'), findsOneWidget);
    expect(find.text('Lightを選ぶ'), findsNothing);
    expect(find.text('Proを選ぶ'), findsNothing);
    await tester.scrollUntilVisible(find.text('支払い方法・請求履歴を開く'), 200);
    await tester.tap(find.text('支払い方法・請求履歴を開く'));
    expect(managed, 1);
  });

  testWidgets('pending actions disable purchases, management, and reload', (
    tester,
  ) async {
    var calls = 0;
    await show(
      tester,
      pending: true,
      portal: () => calls++,
      reload: () => calls++,
    );
    for (final label in ['支払い方法を登録', '支払い方法・請求履歴を開く', '再読み込み']) {
      await tester.scrollUntilVisible(find.text(label), 200);
      await tester.tap(find.text(label));
    }
    expect(calls, 0);
    expect(find.text('Stripeを開く準備をしています…'), findsOneWidget);
  });

  testWidgets('a missing payment method directs members to manage billing', (
    tester,
  ) async {
    var managed = 0;
    await show(
      tester,
      portal: () => managed++,
    );
    expect(
      find.text('CIを開始するには、このチームの請求用カードを登録してください。'),
      findsOneWidget,
    );
    expect(find.text('CIの利用にはプランの購入が必要です。'), findsNothing);
    expect(find.text('Lightを選ぶ'), findsNothing);
    expect(find.text('Proを選ぶ'), findsNothing);
    await tester.scrollUntilVisible(find.text('支払い方法・請求履歴を開く'), 200);
    await tester.tap(find.text('支払い方法・請求履歴を開く'));
    expect(managed, 1);
  });

  testWidgets('pending card setup keeps management and reload accessible', (
    tester,
  ) async {
    var managed = 0;
    var reloaded = 0;
    await show(
      tester,
      blockReason: 'payment_pending',
      card: CardSetupStatus.pending,
      portal: () => managed++,
      reload: () => reloaded++,
    );
    expect(find.text('カード登録の完了を待っています。'), findsOneWidget);
    expect(find.text('Lightを選ぶ'), findsNothing);
    expect(find.text('Proを選ぶ'), findsNothing);
    await tester.scrollUntilVisible(find.text('支払い方法・請求履歴を開く'), 200);
    await tester.tap(find.text('支払い方法・請求履歴を開く'));
    await tester.scrollUntilVisible(find.text('再読み込み'), 200);
    await tester.tap(find.text('再読み込み'));
    expect(managed, 1);
    expect(reloaded, 1);
  });

  testWidgets('a Stripe return does not change the server access decision', (
    tester,
  ) async {
    var reloads = 0;
    await show(tester, returned: true, reload: () => reloads++);
    expect(find.textContaining('Stripeから戻りました'), findsOneWidget);
    expect(find.text('CIを利用できます'), findsNothing);
    expect(find.text('CIを開始するには、このチームの請求用カードを登録してください。'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('再読み込み'), 200);
    await tester.tap(find.text('再読み込み'));
    expect(reloads, 1);
  });

  testWidgets('disabled billing hides payment controls', (tester) async {
    await show(tester, enabled: false);
    expect(find.textContaining('課金機能を利用できません'), findsOneWidget);
    expect(find.text('Lightを選ぶ'), findsNothing);
    expect(find.text('支払い方法・請求履歴を開く'), findsNothing);
    expect(find.text('m.aoki@openci.org'), findsNothing);
  });

  testWidgets('fits a narrow viewport with enlarged text', (tester) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await show(tester, returned: true, usage: summary);
    await tester.scrollUntilVisible(find.text('料金の内訳'), 200);
    await tester.tap(find.text('料金の内訳'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('再読み込み'), 200);
    expect(tester.takeException(), isNull);
  });
}
