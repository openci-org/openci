import 'package:firebase_core/firebase_core.dart';

/// Compile-time configuration for the offline login widget test.
abstract final class DefaultFirebaseOptions {
  static const web = FirebaseOptions(
    apiKey: 'unused',
    appId: 'unused',
    messagingSenderId: 'unused',
    projectId: 'demo-goldens',
  );
  static const android = web;
  static const ios = web;
  static const macos = web;
  static const currentPlatform = web;
}
