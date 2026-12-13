import 'package:test/test.dart';

import '../dashboard/android/apksim.dart' show startupPassed;

void main() {
  const success = '''
INSTRUMENTATION_STATUS: test=Dashboard shows the sign-in screen
INSTRUMENTATION_STATUS_CODE: 0
OK (1 test)
INSTRUMENTATION_CODE: -1
''';

  test('requires the named startup test and a successful result', () {
    expect(startupPassed(success), isTrue);
    expect(startupPassed(success.replaceFirst('Dashboard', 'Other')), isFalse);
    expect(startupPassed(success.replaceFirst('CODE: 0', 'CODE: -2')), isFalse);
    expect(startupPassed(success.replaceFirst('OK (1 test)', '')), isFalse);
    expect(startupPassed('OK (0 tests)'), isFalse);
    expect(startupPassed('${success}FAILURES!!!'), isFalse);
  });
}
