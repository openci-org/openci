import 'package:test/test.dart';

import '../dashboard/android/apksim.dart' show startupPassed;

void main() {
  const start = 'I flutter : 00:00 +0: Dashboard shows the sign-in screen';
  const pass = 'I flutter : 00:00 +2: All tests passed!';
  const fail = 'I flutter : 00:00 +1 -1: Some tests failed.';

  test('requires the startup test and its completed run', () {
    expect(startupPassed('$start\n$pass'), isTrue);
    expect(startupPassed(pass), isFalse);
    expect(startupPassed('$start (skipped)\n$pass'), isFalse);
    expect(startupPassed(start), isFalse);
    expect(startupPassed('$start\n$fail'), isFalse);
    expect(startupPassed('$start\n$pass\n$fail'), isFalse);
    expect(startupPassed('$start\n$pass\nFatal signal 11'), isFalse);
    expect(startupPassed('$start\n$pass\nFATAL EXCEPTION'), isFalse);
  });
}
