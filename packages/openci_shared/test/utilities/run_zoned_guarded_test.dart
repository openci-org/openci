import 'dart:async';
import 'dart:io';

import 'package:openci_shared/openci_shared.dart';
import 'package:test/test.dart';

class _RecordingStderr implements Stdout {
  final lines = <String>[];

  @override
  void writeln([Object? object = '']) => lines.add('$object');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('awaits successful work without terminating the process', () async {
    final work = Completer<void>();
    var finished = false;
    final exitCodes = <int>[];
    final future = openCIRunZonedGuarded(() async {
      await work.future;
      finished = true;
    }, exitProcess: exitCodes.add);

    expect(finished, isFalse);
    work.complete();
    await future;
    expect(finished, isTrue);
    expect(exitCodes, isEmpty);
  });

  for (final mode in ['synchronous', 'asynchronous', 'unawaited']) {
    test('reports $mode errors before terminating with exit code 1', () async {
      final error = StateError('fatal $mode error');
      final stack = StackTrace.fromString('original guarded stack');
      final output = _RecordingStderr();
      final exited = Completer<int>();

      Future<void> body() {
        if (mode == 'synchronous') Error.throwWithStackTrace(error, stack);
        if (mode == 'asynchronous') {
          return Future<void>.delayed(
            Duration.zero,
            () => Error.throwWithStackTrace(error, stack),
          );
        }
        scheduleMicrotask(() => Error.throwWithStackTrace(error, stack));
        return Future<void>.value();
      }

      IOOverrides.runZoned(
        () => unawaited(
          openCIRunZonedGuarded(
            body,
            exitProcess: (code) {
              expect(output.lines, hasLength(2));
              exited.complete(code);
            },
          ),
        ),
        stderr: () => output,
      );

      expect(await exited.future.timeout(const Duration(seconds: 5)), 1);
      expect(output.lines, [
        'FATAL UNCAUGHT ERROR: $error',
        stack.toString(),
      ]);
    });
  }
}
