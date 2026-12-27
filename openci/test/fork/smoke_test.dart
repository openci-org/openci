import 'package:test/test.dart';

import '../../fork/smoke.dart' as smoke;

void main() {
  test('allows a fork environment with disabled preview outputs', () {
    smoke.checkForkEnvironment(const {
      'OPENCI_RUN_NUMBER': '42',
      'OPENCI_PR_QR_OUTPUT': '',
      'OPENCI_FAD_PR_OUTPUT': '',
    });
  });

  for (final key in [
    'FIREBASE_OPTIONS_DART_BASE64',
    'OPENCI_CACHE_TOKEN',
    'OPENCI_CACHE_URL',
    'OPENCI_PR_COMMENT_TOKEN',
    'OPENCI_PR_COMMENT_URL',
    'OPENCI_PR_QR_OUTPUT',
    'OPENCI_FAD_PR_OUTPUT',
  ]) {
    test('rejects $key without revealing its value', () {
      expect(
        () => smoke.checkForkEnvironment({key: 'private-value'}),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            isNot(contains('private-value')),
          ),
        ),
      );
    });
  }
}
