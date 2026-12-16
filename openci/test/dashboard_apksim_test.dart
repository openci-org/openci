import 'package:test/test.dart';

import '../dashboard/android/apksim.dart' show DashboardResult;

void main() {
  const visible = 'I flutter : E2E: dashboard visible';
  const pass = 'I flutter : 00:04 +1: All tests passed!';
  const fail = 'I flutter : 00:04 +0 -1: Some tests failed.';
  bool passed(List<String> lines, {int status = 0}) {
    final result = DashboardResult();
    lines.forEach(result.consume);
    return result.passed(status);
  }

  test('requires sign-in before suite success and a clean exit', () {
    expect(passed([visible, pass]), isTrue);
    expect(passed([pass]), isFalse);
    expect(passed([pass, visible]), isFalse);
    expect(passed([visible]), isFalse);
    expect(passed([visible, pass], status: 124), isFalse);
  });

  test('failures and crashes take precedence over success', () {
    for (final error in [fail, 'Fatal signal 11', 'FATAL EXCEPTION']) {
      expect(passed([visible, error, pass]), isFalse);
      expect(passed([visible, pass, error]), isFalse);
    }
  });

  test('does not echo raw logs', () {
    final result = DashboardResult();
    expect(result.consume('Firebase: private data'), isNull);
    expect(
      result.consume('private data: All tests passed!'),
      'All tests passed!',
    );
  });
}
