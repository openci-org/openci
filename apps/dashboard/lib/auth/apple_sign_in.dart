import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

bool get supportsAppleSignIn =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;

Future<({OAuthCredential credential, String authorizationCode})?>
_requestAppleCredential(List<AppleIDAuthorizationScopes> scopes) async {
  final nonce = generateNonce();
  try {
    final response = await SignInWithApple.getAppleIDCredential(
      scopes: scopes,
      nonce: sha256.convert(utf8.encode(nonce)).toString(),
    );
    final token = response.identityToken;
    if (token == null || token.isEmpty) {
      throw FirebaseAuthException(code: 'invalid-credential');
    }
    return (
      credential: AppleAuthProvider.credentialWithIDToken(
        token,
        nonce,
        AppleFullPersonName(
          givenName: response.givenName,
          familyName: response.familyName,
        ),
      ),
      authorizationCode: response.authorizationCode,
    );
  } on SignInWithAppleAuthorizationException catch (error) {
    if (error.code == AuthorizationErrorCode.canceled) return null;
    throw FirebaseAuthException(code: 'apple-sign-in-failed');
  }
}

Future<UserCredential?> signInWithApple(FirebaseAuth auth) async {
  final result = await _requestAppleCredential([
    AppleIDAuthorizationScopes.email,
    AppleIDAuthorizationScopes.fullName,
  ]);
  if (result == null) return null;
  return auth.signInWithCredential(result.credential);
}

/// Refresh consent for the same user and revoke the grant before deletion.
/// Returns false when the user dismisses Apple's prompt.
Future<bool> revokeAppleAuthorization(FirebaseAuth auth, User user) async {
  final result = await _requestAppleCredential([]);
  if (result == null) return false;
  if (result.authorizationCode.isEmpty) {
    throw FirebaseAuthException(code: 'invalid-credential');
  }
  await user.reauthenticateWithCredential(result.credential);
  await auth.revokeTokenWithAuthorizationCode(result.authorizationCode);
  return true;
}
