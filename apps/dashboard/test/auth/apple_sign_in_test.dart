@TestOn('vm')
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dashboard/auth/apple_sign_in.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(
    'com.aboutyou.dart_packages.sign_in_with_apple',
  );
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final requests = <Map<Object?, Object?>>[];
  late _Auth auth;

  setUp(() {
    auth = _Auth();
    requests.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'performAuthorizationRequest');
      requests.add((call.arguments as List).single as Map<Object?, Object?>);
      return {
        'type': 'appleid',
        'identityToken': 'identity',
        'authorizationCode': 'grant',
      };
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'exchanges a fresh nonce-bound credential on the selected connection',
    () async {
      await signInWithApple(auth);
      await signInWithApple(auth);
      expect(auth.credentials.map((c) => c.rawNonce).toSet(), hasLength(2));
      for (var i = 0; i < 2; i++) {
        final credential = auth.credentials[i];
        expect(credential.providerId, 'apple.com');
        expect(credential.idToken, 'identity');
        expect(
          requests[i]['nonce'],
          sha256.convert(utf8.encode(credential.rawNonce!)).toString(),
        );
        expect(requests[i]['scopes'], ['email', 'fullName']);
      }
    },
  );

  test(
    'revocation reauthenticates the same user before sending the fresh code',
    () async {
      final user = _User(auth.events);
      expect(await revokeAppleAuthorization(auth, user), isTrue);
      expect(auth.events, ['reauthenticate', 'revoke grant']);
      expect(requests.single['scopes'], isEmpty);
    },
  );

  test(
    'canceling the Apple prompt leaves sign-in and deletion untouched',
    () async {
      messenger.setMockMethodCallHandler(channel, (_) async {
        throw PlatformException(code: 'authorization-error/canceled');
      });
      expect(await signInWithApple(auth), isNull);
      expect(await revokeAppleAuthorization(auth, _User(auth.events)), isFalse);
      expect(auth.credentials, isEmpty);
      expect(auth.events, isEmpty);
    },
  );

  test(
    'a different Apple account cannot revoke the signed-in user’s grant',
    () async {
      final user = _User(auth.events, mismatch: true);
      await expectLater(
        revokeAppleAuthorization(auth, user),
        throwsA(isA<FirebaseAuthException>()),
      );
      expect(auth.events, ['reauthenticate']);
    },
  );
}

class _Auth extends Fake implements FirebaseAuth {
  final credentials = <OAuthCredential>[];
  final events = <String>[];

  @override
  Future<UserCredential> signInWithCredential(AuthCredential credential) async {
    credentials.add(credential as OAuthCredential);
    return _Credential();
  }

  @override
  Future<void> revokeTokenWithAuthorizationCode(
    String authorizationCode,
  ) async {
    events.add('revoke $authorizationCode');
  }
}

class _User extends Fake implements User {
  _User(this.events, {this.mismatch = false});
  final List<String> events;
  final bool mismatch;

  @override
  Future<UserCredential> reauthenticateWithCredential(
    AuthCredential credential,
  ) async {
    events.add('reauthenticate');
    if (mismatch) throw FirebaseAuthException(code: 'user-mismatch');
    return _Credential();
  }
}

class _Credential extends Fake implements UserCredential {}
