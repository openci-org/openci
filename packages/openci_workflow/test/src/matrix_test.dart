import 'package:openci_workflow/openci_workflow.dart';
import 'package:test/test.dart';

void main() {
  late OpenCI ci;
  final commands = <String>[];
  final directories = <String>[];
  setUp(() {
    commands.clear();
    directories.clear();
    ci = OpenCI(
      workflowName: 'integration',
      machine: MachineType.linuxLarge,
      flutterVersion: FlutterVersion.v3_50_3,
      workspacePath: '/repo',
      currentWorkingDirectory: 'app',
      ciTriggers: [],
      commandRunner: (command, {required workingDirectory}) async {
        commands.add(command);
        directories.add(workingDirectory);
      },
    );
  });

  test('builds once and reuses one APK for both routes', () async {
    final artifact = await ci.flutter.buildApkForIntegrationTest();
    await ci.matrix(
      machine: MachineType.linuxMedium,
      values: ['player-diary', 'coach-diary'],
      run: (job, scenario) async {
        expect(job.machine, MachineType.linuxMedium);
        expect(job.flutterVersion, ci.flutterVersion);
        await job.flutter.runIntegrationTest(apk: artifact, scenario: scenario);
      },
    );
    expect(ci.machine, MachineType.linuxLarge);
    expect(directories, List.filled(3, '/repo/app'));
    expect(commands, [
      "flutter build apk --debug --target 'integration_test/bundle.dart' "
          "--dart-define=INTEGRATION_TEST_SHOULD_REPORT_RESULTS_TO_NATIVE=false",
      for (final scenario in ['player-diary', 'coach-diary'])
        "flutter drive --driver 'test_driver/integration_test.dart' "
            "--target 'integration_test/bundle.dart' "
            "--use-application-binary 'build/app/outputs/flutter-apk/app-debug.apk' "
            "--route '/e2e/$scenario'",
    ]);
  });

  test('retains the custom project, target and flavored APK', () async {
    final apk = await ci.flutter.buildApkForIntegrationTest(
      dir: 'mobile',
      flavor: 'prod',
      target: 'test bundle.dart',
      targetPlatform: 'android-x64',
      dartDefineFromFile: 'my defines.json',
    );
    await ci.flutter.runIntegrationTest(
      apk: apk,
      scenario: 'a/b',
      deviceId: 'emulator-5554',
      driver: 'driver.dart',
    );
    expect(directories, ['/repo/mobile', '/repo/mobile']);
    expect(
      commands.first,
      contains(
        "--flavor 'prod' --target-platform 'android-x64' --dart-define-from-file='my defines.json'",
      ),
    );
    expect(
      commands.last,
      contains(
        "-d 'emulator-5554' --driver 'driver.dart' --target 'test bundle.dart'",
      ),
    );
    expect(commands.last, endsWith("app-prod-debug.apk' --route '/e2e/a%2Fb'"));
  });

  test('validates all entries before running any', () async {
    for (final values in [
      <String>[],
      ['a', ' '],
      ['a', 'a'],
    ]) {
      await expectLater(
        ci.matrix(values: values, run: (job, value) => job.run(value)),
        throwsArgumentError,
      );
    }
    expect(commands, isEmpty);
  });

  test('propagates the first error and stops', () async {
    await expectLater(
      ci.matrix(
        values: ['a', 'b'],
        run: (job, value) async {
          await job.run(value);
          throw StateError('failed');
        },
      ),
      throwsStateError,
    );
    expect(commands, ['a']);
  });
}
