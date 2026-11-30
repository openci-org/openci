@TestOn('linux && vm')
library;

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:alchemist/alchemist.dart';
import 'package:dashboard/app_strings.dart';
import 'package:dashboard/auth/auth_page.dart';
import 'package:dashboard/connections/connection_profile.dart';
import 'package:dashboard/connections/connection_store.dart';
import 'package:dashboard/connections/connection_store_provider.dart';
import 'package:dashboard/connections/local_development_connection.dart';
import 'package:dashboard/utilities/shared_preferences_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/golden_viewport.dart';

const _fontFamily = 'Dashboard Golden Noto Sans JP';

Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final loader = FontLoader(_fontFamily);
    final font = File('../website/src/assets/fonts/NotoSansJP.ttf');
    loader.addFont(font.readAsBytes().then(ByteData.sublistView));
    await loader.load();
  });

  late ConnectionStore store;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    store = ConnectionStore(
      prefs,
      const ConnectionProfile(
        id: 'cloud',
        name: 'Cloud',
        apiUrl: 'https://example.com',
        firebase: {},
      ),
    );
  });

  await AlchemistConfig.runWithConfig(
    config: const AlchemistConfig(
      platformGoldensConfig: PlatformGoldensConfig(enabled: false),
      ciGoldensConfig: CiGoldensConfig(obscureText: false),
    ),
    run: () async {
      for (final viewport in GoldenViewport.values) {
        if (viewport == GoldenViewport.iPhoneSE3) continue;
        await goldenTest(
          'renders the Japanese login page on ${viewport.name}',
          fileName: 'login_${viewport.fileSuffix}',
          constraints: BoxConstraints.tight(viewport.size),
          pumpWidget: viewport.pumpWidget,
          pumpBeforeTest: (tester) async {
            await tester.pumpAndSettle();
            _expectViewport(tester, viewport);
          },
          builder: () => _buildLoginPage(store),
        );
      }
    },
  );

  testWidgets('renders the full Japanese login page on iPhoneSE3', (
    tester,
  ) async {
    const viewport = GoldenViewport.iPhoneSE3;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = viewport.size;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final boundaryKey = GlobalKey();
    await viewport.pumpWidget(
      tester,
      RepaintBoundary(key: boundaryKey, child: _buildLoginPage(store)),
    );
    await tester.pumpAndSettle();
    _expectViewport(tester, viewport);
    expect(find.text(t.auth.login).hitTestable(), findsOneWidget);

    final setup = find.text(t.auth.useYourFirebase);
    final position = Scrollable.of(
      tester.element(setup),
      axis: Axis.vertical,
    ).position;
    final image = await _captureFullScroll(
      tester,
      tester.renderObject(find.byKey(boundaryKey)),
      position,
    );
    addTearDown(image.dispose);
    expect(setup.hitTestable(), findsOneWidget);
    await expectLater(
      image,
      matchesGoldenFile('goldens/ci/login_${viewport.fileSuffix}.png'),
    );
  }, tags: ['golden']);
}

void _expectViewport(WidgetTester tester, GoldenViewport viewport) {
  final page = find.byType(AuthPage);
  expect(tester.getSize(page), viewport.size);
  expect(
    MediaQuery.displayFeaturesOf(tester.element(page)),
    viewport.displayFeatures,
  );
  expect(find.text(t.auth.login), findsOneWidget);
}

Future<ui.Image> _captureFullScroll(
  WidgetTester tester,
  RenderRepaintBoundary boundary,
  ScrollPosition position,
) async {
  final width = boundary.size.width;
  final viewportHeight = boundary.size.height.round();
  final fullHeight = viewportHeight + position.maxScrollExtent.ceil();
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final paint = Paint()..filterQuality = FilterQuality.none;

  for (var top = 0; top < fullHeight; top += viewportHeight) {
    final offset = math.min(top.toDouble(), position.maxScrollExtent);
    if (position.pixels != offset) {
      position.jumpTo(offset);
      await tester.pumpAndSettle();
    }
    final frame = boundary.toImageSync();
    // The last viewport can overlap the previous one. Keep only the new rows.
    canvas.save();
    canvas.clipRect(
      Rect.fromLTRB(0, top.toDouble(), width, fullHeight.toDouble()),
    );
    canvas.drawImage(frame, Offset(0, offset.ceilToDouble()), paint);
    canvas.restore();
    frame.dispose();
  }
  final picture = recorder.endRecording();
  final image = picture.toImageSync(width.round(), fullHeight);
  picture.dispose();
  return image;
}

Widget _buildLoginPage(ConnectionStore store) {
  return TranslationProvider(
    child: ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(store.prefs),
        connectionStoreProvider.overrideWithValue(store),
        localDevelopmentConnectionProvider.overrideWithValue(null),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: AppLocale.ja.flutterLocale,
        supportedLocales: AppLocaleUtils.supportedLocales,
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: ThemeData(fontFamily: _fontFamily),
        home: const AuthPage(),
      ),
    ),
  );
}
