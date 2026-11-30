import 'dart:ui';

import 'package:flutter/widgets.dart' show Widget;
import 'package:flutter_test/flutter_test.dart';

/// Logical screen sizes for the Dashboard goldens, with the fold on the
/// unfolded Pixel 9 Pro Fold taken from the Chrome DevTools device preset.
enum GoldenViewport {
  iPhone18Pro('iphone_18_pro', Size(402, 874)),
  iPhoneSE3('iphone_se_3', Size(375, 667)),
  tablet('tablet', Size(768, 1024)), // iPad Mini, portrait
  web('web', Size(1440, 900)), // Laptop with HiDPI screen, landscape
  foldable(
    'foldable',
    Size(836, 842),
    displayFeatures: [
      DisplayFeature(
        bounds: Rect.fromLTWH(418, 0, 0, 842),
        type: DisplayFeatureType.fold,
        state: DisplayFeatureState.postureFlat,
      ),
    ],
  );

  const GoldenViewport(
    this.fileSuffix,
    this.size, {
    this.displayFeatures = const [],
  });

  final String fileSuffix;
  final Size size;
  final List<DisplayFeature> displayFeatures;

  Future<void> pumpWidget(WidgetTester tester, Widget widget) {
    tester.view.displayFeatures = displayFeatures;
    addTearDown(tester.view.resetDisplayFeatures);
    return tester.pumpWidget(widget);
  }
}
