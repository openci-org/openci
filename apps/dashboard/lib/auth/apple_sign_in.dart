import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const _appleChannel = MethodChannel('org.openci.dashboard/apple_sign_in');

bool get supportsAppleSignIn =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;

Future<({OAuthCredential credential, String authorizationCode})?>
_requestAppleCredential({required bool requestProfile}) async {
  final random = Random.secure();
  final nonce = base64UrlEncode(
    List<int>.generate(32, (_) => random.nextInt(256)),
  ).replaceAll('=', '');
  final response = await _appleChannel.invokeMapMethod<String, String>(
    'requestCredential',
    {
      'requestProfile': requestProfile,
      'nonce': sha256.convert(utf8.encode(nonce)).toString(),
    },
  );
  if (response == null) return null; // The user dismissed the Apple sheet.
  final token = response['identityToken'];
  if (token == null || token.isEmpty) {
    throw FirebaseAuthException(code: 'invalid-credential');
  }
  return (
    credential: AppleAuthProvider.credentialWithIDToken(
      token,
      nonce,
      AppleFullPersonName(
        givenName: response['givenName'],
        familyName: response['familyName'],
      ),
    ),
    authorizationCode: response['authorizationCode'] ?? '',
  );
}

Future<UserCredential?> signInWithApple(FirebaseAuth auth) async {
  final result = await _requestAppleCredential(requestProfile: true);
  if (result == null) return null;
  return auth.signInWithCredential(result.credential);
}

/// Refresh consent for the same user and revoke the grant before deletion.
/// Returns false when the user dismisses Apple's prompt.
Future<bool> revokeAppleAuthorization(FirebaseAuth auth, User user) async {
  final result = await _requestAppleCredential(requestProfile: false);
  if (result == null) return false;
  if (result.authorizationCode.isEmpty) {
    throw FirebaseAuthException(code: 'invalid-credential');
  }
  await user.reauthenticateWithCredential(result.credential);
  await auth.revokeTokenWithAuthorizationCode(result.authorizationCode);
  return true;
}
