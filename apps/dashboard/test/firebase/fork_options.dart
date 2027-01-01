import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

/// Non-secret stand-in for the generated lib/firebase_options.dart on fork PRs.
abstract final class DefaultFirebaseOptions {
  static final web = _options('web');
  static final android = _options('android');
  static final ios = _options('ios');
  static final macos = _options('macos');

  static FirebaseOptions get currentPlatform {
    if (kIsWeb) return web;
    return switch (defaultTargetPlatform) {
      TargetPlatform.android => android,
      TargetPlatform.iOS => ios,
      TargetPlatform.macOS => macos,
      _ => throw UnsupportedError(
        'Unsupported platform $defaultTargetPlatform',
      ),
    };
  }

  static FirebaseOptions _options(String platform) => FirebaseOptions(
    apiKey: 'demo-openci-api-key',
    appId: 'demo-openci-$platform',
    messagingSenderId: '1234567890',
    projectId: 'demo-openci',
    storageBucket: 'demo-openci.appspot.com',
    iosClientId: 'demo-$platform.apps.googleusercontent.com',
  );
}
