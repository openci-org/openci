import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openci_integration_test/openci_integration_test.dart';

void main() {
  test('leaves HTTP overrides unchanged without a runner CA asset', () async {
    final previous = HttpOverrides.current;
    await openciIntegrationTest.initialized();
    expect(HttpOverrides.current, same(previous));
  });
}
