import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:openci_workflow/openci_workflow.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory sdk;
  late OpenCI ci;
  const image = 'system-images;android-35;google_apis;x86_64';
  List<Map<String, dynamic>> events() => File('${sdk.path}/events')
      .readAsLinesSync()
      .map((line) => jsonDecode(line) as Map<String, dynamic>)
      .toList();

  setUp(() async {
    sdk = await Directory.systemTemp.createTemp('test-android-sdk-');
    addTearDown(() => sdk.delete(recursive: true));
    ci = await OpenCI.init(workflowName: 'Android test', ciTriggers: []);
    await File('${sdk.path}/mode').writeAsString('ready');
    final fixture = await File(
      'test/fixtures/android_sdk_tool.dart',
    ).readAsString();
    final executables = <String>[];
    for (final path in [
      'cmdline-tools/latest/bin/sdkmanager',
      'cmdline-tools/latest/bin/avdmanager',
      'emulator/emulator',
      'platform-tools/adb',
    ]) {
      final executable = File('${sdk.path}/$path');
      await executable.parent.create(recursive: true);
      await executable.writeAsString(
        '#!${Platform.resolvedExecutable}\n$fixture',
      );
      executables.add(executable.path);
    }
    final chmod = await Process.run('chmod', ['+x', ...executables]);
    expect(chmod.exitCode, 0);
  });

  test(
    'installs a missing image and waits for its own adb device to boot',
    () async {
      const device = 'Pixel 2';
      final emulator = await ci.launchAndroidEmulator(
        sdkRoot: sdk.path,
        systemImage: image,
        device: device,
      );
      addTearDown(emulator.dispose);
      expect(emulator.id, 'emulator-5584');
      final calls = events();
      expect(calls.map((call) => call['event']), [
        'sdkmanager',
        'avdmanager',
        'emulator',
        'adb',
        'adb',
      ]);
      expect(calls.first['args'], [image]);
      final home = Directory(calls[1]['home'] as String);
      final avdName = p.basename(home.path);
      expect(calls[1]['args'], [
        'create',
        'avd',
        '-n',
        avdName,
        '-k',
        image,
        '-d',
        device,
      ]);
      expect(calls[2]['home'], home.path);
      expect(
        calls[2]['args'],
        containsAllInOrder(['-avd', avdName, '-no-window']),
      );
      for (final probe in calls.skip(3)) {
        expect(probe['args'], [
          '-s',
          emulator.id,
          'shell',
          'getprop',
          'sys.boot_completed',
        ]);
      }
      expect(home.existsSync(), isTrue);
      await Future.wait([emulator.dispose(), emulator.dispose()]);
      await expectLater(emulator.ble.turnOn(), throwsStateError);
      expect(
        events().where((call) => call['event'] == 'stopped'),
        hasLength(1),
      );
      expect(home.existsSync(), isFalse);
    },
  );

  for (final (machine, memoryMiB, cores) in [
    (MachineType.linuxLarge, 6144, 3),
    (MachineType.linuxMedium, 1536, 2),
    (MachineType.macOsLatest, 1536, 2),
  ]) {
    test('${machine.name} requests $cores cores, $memoryMiB MiB', () async {
      final runner = await OpenCI.init(
        workflowName: 'Android test',
        ciTriggers: [],
        machine: machine,
      );
      final emulator = await runner.launchAndroidEmulator(
        sdkRoot: sdk.path,
        systemImage: image,
      );
      addTearDown(emulator.dispose);
      final launch = events().singleWhere((e) => e['event'] == 'emulator');
      expect(
        launch['args'],
        containsAllInOrder(['-memory', '$memoryMiB', '-cores', '$cores']),
      );
    });
  }

  test(
    'waits for each requested Bluetooth state on the selected emulator',
    () async {
      final emulator = await ci.launchAndroidEmulator(
        sdkRoot: sdk.path,
        systemImage: image,
      );
      addTearDown(emulator.dispose);
      final setupCalls = events().length;

      final ble = emulator.ble;
      await File('${sdk.path}/mode').writeAsString('slow-bluetooth');
      await ble.turnOff();
      await ble.turnOn();

      final shell = ['-s', emulator.id, 'shell'];
      final hasBle = [
        ...shell,
        'pm',
        'has-feature',
        'android.hardware.bluetooth_le',
      ];
      expect(events().skip(setupCalls).map((call) => call['args']), [
        hasBle,
        [...shell, 'cmd', 'bluetooth_manager', 'disable'],
        [...shell, 'cmd', 'bluetooth_manager', 'wait-for-state:STATE_OFF'],
        [...shell, 'cmd', 'bluetooth_manager', 'wait-for-state:STATE_OFF'],
        hasBle,
        [...shell, 'cmd', 'bluetooth_manager', 'enable'],
        [...shell, 'cmd', 'bluetooth_manager', 'wait-for-state:STATE_ON'],
      ]);
    },
  );

  test(
    'stops if the emulator lacks BLE support',
    () async {
      await File('${sdk.path}/mode').writeAsString('no-ble');
      final emulator = await ci.launchAndroidEmulator(
        sdkRoot: sdk.path,
        systemImage: image,
      );
      addTearDown(emulator.dispose);
      final setupCalls = events().length;

      await expectLater(
        emulator.ble.turnOn(),
        throwsA(
          isA<ProcessException>().having((e) => e.message, 'message', 'false'),
        ),
      );
      expect(events().skip(setupCalls).single['args'], [
        '-s',
        emulator.id,
        'shell',
        'pm',
        'has-feature',
        'android.hardware.bluetooth_le',
      ]);
    },
  );

  test(
    'reports a failure waiting for Bluetooth to turn off',
    () async {
      await File('${sdk.path}/mode').writeAsString('bluetooth-stays-on');
      final emulator = await ci.launchAndroidEmulator(
        sdkRoot: sdk.path,
        systemImage: image,
      );
      addTearDown(emulator.dispose);

      await expectLater(
        emulator.ble.turnOff(),
        throwsA(
          isA<ProcessException>().having(
            (e) => e.message,
            'message',
            contains('wait-for-state:STATE_OFF: Failed with status=-1'),
          ),
        ),
      );
    },
  );

  test(
    'reuses a cached image and removes the AVD directory on setup failure',
    () async {
      await File(
        '${sdk.path}/${image.replaceAll(';', '/')}/system.img',
      ).create(recursive: true);
      await File('${sdk.path}/mode').writeAsString('bad-device');
      await expectLater(
        ci.launchAndroidEmulator(sdkRoot: sdk.path, systemImage: image),
        throwsA(
          isA<ProcessException>().having(
            (e) => e.message,
            'message',
            contains('Unknown device profile'),
          ),
        ),
      );
      final call = events().single;
      expect(call['event'], 'avdmanager');
      expect(Directory(call['home'] as String).existsSync(), isFalse);
    },
  );

  test('reports an emulator exiting before it sends its port', () async {
    await File('${sdk.path}/mode').writeAsString('early-exit');
    await expectLater(
      ci.launchAndroidEmulator(sdkRoot: sdk.path, systemImage: image),
      throwsA(
        isA<StateError>().having((e) => e.message, 'message', contains('42')),
      ),
    );
    final call = events().last;
    expect(call['event'], 'emulator');
    expect(Directory(call['home'] as String).existsSync(), isFalse);
  });

  test('stops the emulator and removes its AVD on boot timeout', () async {
    await File('${sdk.path}/mode').writeAsString('never-ready');
    await expectLater(
      ci.launchAndroidEmulator(
        sdkRoot: sdk.path,
        systemImage: image,
        bootTimeout: const Duration(seconds: 4),
      ),
      throwsA(isA<TimeoutException>()),
    );
    final calls = events();
    expect(calls.map((call) => call['event']), contains('adb'));
    expect(calls.last['event'], 'stopped');
    expect(Directory(calls.last['home'] as String).existsSync(), isFalse);
  });
}
