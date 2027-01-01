import 'package:dashboard/app_strings.dart';
import 'package:dashboard/dashboard_theme.dart';
import 'package:dashboard/secret_manager/supabase_secret_layout.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('Long key lists keep the team and Add action visible', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final t = AppLocale.ja.translations.secrets;
    var added = false;
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: dashboardTheme(),
          home: SecretLayout(
            title: t.management,
            teamName: 'Haru',
            list: SliverList.builder(
              itemCount: 100,
              itemBuilder: (_, index) => ListTile(title: Text('KEY_$index')),
            ),
            actions: [
              FilledButton(
                onPressed: () => added = true,
                child: Text(t.addTitle),
              ),
            ],
          ),
        ),
      ),
    );
    final team = find.text('Haru');
    final add = find.byType(FilledButton);
    final initialTeam = tester.getRect(team);
    final initialAdd = tester.getRect(add);
    expect(initialAdd.left, 20);
    expect(initialAdd.right, 370);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -820));
    await tester.pumpAndSettle();
    expect(find.text('KEY_0'), findsNothing);
    expect(tester.getRect(team), initialTeam);
    expect(tester.getRect(add), initialAdd);
    await tester.tap(add);
    expect(added, isTrue);
  });
}
