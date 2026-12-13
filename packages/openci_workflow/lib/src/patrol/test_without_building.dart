part of 'patrol_ci.dart';

extension _PrebuiltPatrolTests on PatrolCI {
  Future<PatrolTestResult> _testWithoutBuilding({
    required String device,
    required String directory,
    required bool captureVideo,
    required bool verbose,
  }) async {
    final args = ['--debug', ..._deviceArguments(device)];
    Future<void> runTests() => _runCli(
      'test-without-building',
      args,
      directory: directory,
      verbose: verbose,
    );

    if (captureVideo) {
      final outputDir = await _createVideoOutputDirectory(directory);
      args.addAll([
        '--record-video',
        '--video-size',
        // Without an explicit size, the CI emulator records at full resolution.
        // Its encoder can fall behind and miss the final screens of the test.
        '540x960',
        '--video-output-dir',
        outputDir,
      ]);
      final recordings = Directory(p.join(directory, outputDir));
      try {
        await runTests();
      } catch (error, stack) {
        List<String> urls = const [];
        try {
          urls = await _uploadRecordings(recordings);
        } catch (_) {
          stderr.writeln(
            'Failed to upload Patrol recordings after test failure.',
          );
        }
        if (error is ProcessException && urls.isNotEmpty) {
          Error.throwWithStackTrace(
            PatrolTestFailure(error, PatrolTestResult(urls)),
            stack,
          );
        }
        rethrow;
      }
      return PatrolTestResult(await _uploadRecordings(recordings));
    }
    await runTests();
    return PatrolTestResult(const []);
  }

  Future<String> _createVideoOutputDirectory(String directory) async {
    final videos = Directory(p.join(directory, 'build', 'patrol-videos'));
    await videos.create(recursive: true);
    final output = await videos.createTemp('capture-');
    return p.relative(output.path, from: p.absolute(directory));
  }

  List<String> _deviceArguments(String device) {
    if (device.trim().isEmpty) {
      throw ArgumentError.value(device, 'device', 'Specify a test device.');
    }
    return ['--device', device];
  }
}
