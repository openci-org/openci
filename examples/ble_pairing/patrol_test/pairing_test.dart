import 'dart:convert';
import 'dart:io';

import 'package:ble_pairing_sample/main.dart' as app;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

final _evidence = File(
  '/data/data/org.openci.ble_pairing_sample/files/patrol-bond.json',
);
const _mac = r'[0-9A-F]{2}(?::[0-9A-F]{2}){5}';
const _timeout = Timeout(Duration(minutes: 3));

void main() {
  patrolTest('peripheral', ($) async {
    await _startFresh($);
    await $('Advertise').tap();
    await $('Advertising pairing service').waitUntilVisible();
    // Polling for the heads-up notification can use up Android's pairing timeout.
    await _openPairingNotification($, timeout: const Duration(seconds: 85));
    await $.platform.android.tap(
      const AndroidSelector(
        applicationPackage: 'com.android.settings',
        text: 'Pair',
      ),
      timeout: const Duration(seconds: 20),
    );
    await _verifyPairing($, central: false, openedNotification: true);
    // Keep the server alive until the peer has received the GATT response.
    final readByPeer = File('${_evidence.parent.path}/central-read');
    final deadline = DateTime.now().add(const Duration(seconds: 60));
    while (!await readByPeer.exists() && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    expect(await readByPeer.exists(), isTrue);
  }, timeout: _timeout);

  patrolTest('central', ($) async {
    await _startFresh($);
    await $('Find and pair').tap(settlePolicy: SettlePolicy.noSettle);
    final openedNotification = await _confirmCentralPairingRequest($);
    await _verifyPairing(
      $,
      central: true,
      openedNotification: openedNotification,
    );
  }, timeout: _timeout);

  patrolTest('saved bond', ($) async {
    final saved = jsonDecode(await _evidence.readAsString()) as Map;
    app.main();
    await $('Check saved bonds').tap();
    final savedBond = find.text('Saved bonds (1): ${saved['peer']} BONDED');
    await $(savedBond.first).waitUntilVisible();
  });
}

Future<void> _startFresh(PatrolIntegrationTester $) async {
  app.main();
  await $(find.textContaining('Saved bonds (0):')).waitUntilVisible();
}

Future<void> _verifyPairing(
  PatrolIntegrationTester $, {
  required bool central,
  required bool openedNotification,
}) async {
  final prefix = central ? 'Encrypted value read' : 'Encrypted value served';
  final valueFinder = find.textContaining('$prefix: ');
  await $(valueFinder).waitUntilVisible(timeout: const Duration(seconds: 45));
  final value = $.tester
      .widget<Text>(valueFinder)
      .data!
      .substring(prefix.length + 2);
  expect(value, matches(r'^[a-f0-9]{32}$'));

  final connected = central ? 'Found peripheral' : 'Peripheral connected';
  final line = $.tester.widget<Text>(find.textContaining('$connected: ')).data!;
  final peer = line.substring(connected.length + 2);
  expect(peer, matches('^$_mac\$'));
  // The peripheral's encrypted read and Android's bond broadcast can arrive
  // in either order. The app queries saved bonds when it receives BONDED.
  final savedBond = find.text('Saved bonds (1): $peer BONDED');
  await $(savedBond).waitUntilVisible(timeout: const Duration(seconds: 30));
  expect(find.text('Bond $peer: NONE -> BONDING'), findsOneWidget);
  expect(find.text('Bond $peer: BONDING -> BONDED'), findsOneWidget);
  await _evidence.writeAsString(
    jsonEncode({
      'peer': peer,
      'value': value,
      'confirmed_in_android': true,
      'opened_pairing_notification': openedNotification,
    }),
    flush: true,
  );
}

Iterable<AndroidNativeView> _flatten(List<AndroidNativeView> views) sync* {
  for (final view in views) {
    yield view;
    yield* _flatten(view.children);
  }
}

Future<void> _openPairingNotification(
  PatrolIntegrationTester $, {
  required Duration timeout,
}) async {
  await $.platform.mobile.openNotifications();
  await $.platform.android.tapOnNotificationBySelector(
    const AndroidSelector(text: 'Pairing request'),
    timeout: timeout,
  );
}

Future<bool> _confirmCentralPairingRequest(PatrolIntegrationTester $) async {
  const dialogPackages = {
    'android',
    'com.android.settings',
    'com.android.bluetooth',
    'com.google.android.bluetooth',
  };
  const accept = {'pair', 'pair & connect', 'pair and connect', 'ok'};
  final deadline = DateTime.now().add(const Duration(seconds: 85));
  var openedNotification = false;
  while (DateTime.now().isBefore(deadline)) {
    final tree = await $.platform.android.getNativeViews(null);
    final nodes = _flatten(tree.roots);
    final dialog = nodes.where(
      (v) => dialogPackages.contains(v.applicationPackage),
    );
    if (dialog.any((v) => (v.text ?? '').toLowerCase().contains('pair'))) {
      for (final button in dialog) {
        if (button.isEnabled && accept.contains(button.text?.toLowerCase())) {
          await $.platform.android.tap(
            AndroidSelector(
              applicationPackage: button.applicationPackage,
              text: button.text,
            ),
          );
          return openedNotification;
        }
      }
    }
    final hasRequest = nodes.any(
      (v) =>
          v.applicationPackage == 'com.android.systemui' &&
          [
            v.text,
            v.contentDescription,
          ].any((s) => s?.toLowerCase().contains('pairing request') ?? false),
    );
    if (!openedNotification && hasRequest) {
      await _openPairingNotification($, timeout: const Duration(seconds: 8));
      openedNotification = true;
    }
    await Future<void>.delayed(const Duration(milliseconds: 350));
  }
  fail(
    'Android pairing confirmation did not appear (opened notification: $openedNotification)',
  );
}
