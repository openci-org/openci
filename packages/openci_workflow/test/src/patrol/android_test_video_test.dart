import 'dart:io';

import 'package:openci_workflow/src/patrol/android_test_video.dart';
import 'package:test/test.dart';

void main() {
  late Directory work;
  late File adb;
  late File destination;
  late File mode;

  setUp(() async {
    work = await Directory.systemTemp.createTemp('openci-video-test-');
    addTearDown(() => work.delete(recursive: true));
    adb = File.fromUri(work.uri.resolve('adb'));
    final fixture = await File(
      'test/fixtures/patrol_video_adb.dart',
    ).readAsString();
    await adb.writeAsString('#!${Platform.resolvedExecutable}\n$fixture');
    expect((await Process.run('chmod', ['+x', adb.path])).exitCode, 0);
    destination = File.fromUri(work.uri.resolve('output folder/run.mp4'));
    mode = File.fromUri(work.uri.resolve('mode'));
    await mode.writeAsString('ready');
  });

  Future<void> record(Future<void> Function() runTests) =>
      recordAndroidTestVideo(
        device: 'emulator-5580',
        destination: destination,
        runTests: runTests,
        adb: adb.path,
      );

  test('saves a finalized MP4 on success and on test failure', () async {
    await record(() async {});
    expect(await destination.readAsString(), 'finalized recording');
    await destination.writeAsString('previous run');
    final failure = StateError('Patrol failed');
    await expectLater(
      record(() async => throw failure),
      throwsA(same(failure)),
    );
    expect(await destination.readAsString(), 'finalized recording');
    expect(await destination.parent.list().length, 1);
    expect(work.listSync().where((f) => f.path.endsWith('.mp4')), isEmpty);
  });

  test(
    'a partial pull preserves the previous MP4 and the original failure',
    () async {
      await mode.writeAsString('pull-error');
      await destination.create(recursive: true);
      await destination.writeAsString('previous run');
      await expectLater(
        record(() async {}),
        throwsA(
          isA<ProcessException>().having(
            (e) => e.errorCode,
            'adb exit code',
            19,
          ),
        ),
      );
      final failure = StateError('Patrol failed');
      await expectLater(
        record(() async => throw failure),
        throwsA(same(failure)),
      );
      expect(await destination.readAsString(), 'previous run');
      expect(await destination.parent.list().length, 1);
    },
  );

  test('reports recorder startup failure before running the test', () async {
    await mode.writeAsString('start-error');
    await expectLater(
      record(() async => fail('Patrol ran without a recorder')),
      throwsA(
        isA<ProcessException>().having(
          (e) => e.message,
          'diagnostic',
          contains('encoder unavailable'),
        ),
      ),
    );
    expect(await destination.exists(), isFalse);
  });

  test(
    'reports when the recorder stopped early and keeps the partial MP4',
    () async {
      await mode.writeAsString('stopped-early');
      await expectLater(
        record(() => Future<void>.delayed(const Duration(milliseconds: 300))),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'diagnostic',
            contains('stopped early'),
          ),
        ),
      );
      expect(await destination.readAsString(), 'partial recording');
    },
  );
}
