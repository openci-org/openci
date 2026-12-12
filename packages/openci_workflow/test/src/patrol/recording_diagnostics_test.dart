import 'dart:async';
import 'dart:io';

import 'package:openci_workflow/src/patrol/recording_diagnostics.dart';
import 'package:test/test.dart';

void main() {
  late Directory output;
  const device = 'emulator-5554';

  setUp(() async {
    output = await Directory.systemTemp.createTemp('patrol-diagnostics-');
  });
  tearDown(() => output.delete(recursive: true));

  test('reports remaining MP4 sizes on the selected emulator', () async {
    final message = await recordingDiagnostics(
      output,
      device,
      run: (executable, args, {required timeout}) async {
        expect(executable, 'adb');
        expect(args.take(3), ['-s', device, 'shell']);
        expect(args.last, contains('patrol_*.mp4'));
        expect(timeout, const Duration(seconds: 5));
        return ProcessResult(1, 0, '0\n1234\n', 'private');
      },
    );
    expect(message, contains('0, 1234'));
    expect(message, isNot(contains('private')));
  });

  test('distinguishes no recording from an unavailable emulator', () async {
    for (final (exitCode, error, expected) in [
      (0, '', 'No Patrol MP4 found'),
      (1, 'adb: device offline', 'device offline'),
      (1, "adb: device '$device' not found", 'device not found'),
      (1, 'private', 'exit 1'),
    ]) {
      final message = await recordingDiagnostics(
        output,
        device,
        run: (_, _, {required timeout}) async =>
            ProcessResult(1, exitCode, '', error),
      );
      expect(message, contains(expected));
      expect(message, isNot(contains('private')));
    }
  });

  test(
    'a timeout does not replace the Patrol error or expose adb output',
    () async {
      final message = await recordingDiagnostics(
        output,
        device,
        run: (_, _, {required timeout}) async =>
            throw TimeoutException('private'),
      );
      expect(message, contains('timed out'));
      expect(message, isNot(contains('private')));
    },
  );

  test(
    'a local MP4 with no preview skips adb and hides the filename',
    () async {
      await File('${output.path}/private.mp4').writeAsBytes([42]);
      final message = await recordingDiagnostics(
        output,
        device,
        run: (_, _, {required timeout}) async => fail('Unexpected adb call'),
      );
      expect(message, contains('Local Patrol MP4 found'));
      expect(message, isNot(contains('private')));
    },
  );
}
