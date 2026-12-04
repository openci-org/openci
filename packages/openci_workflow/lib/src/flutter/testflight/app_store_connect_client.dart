import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:http/http.dart' as http;

import '../../app_store_connect_keys.dart';

class AppStoreConnectClient {
  AppStoreConnectClient(this._keys)
    : _privateKey = _decodeKey(_keys),
      _client = http.Client();

  final AppStoreConnectKeys _keys;
  final ECPrivateKey _privateKey;
  final http.Client _client;

  Future<Map<String, dynamic>> request(
    String method,
    String path,
    String action, {
    Map<String, String>? query,
    Map<String, Object?>? body,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final String token;
    try {
      token =
          JWT(
            {'iss': _keys.issuerId, 'aud': 'appstoreconnect-v1'},
            header: {'kid': _keys.keyId},
          ).sign(
            _privateKey,
            algorithm: JWTAlgorithm.ES256,
            expiresIn: const Duration(minutes: 15),
          );
    } catch (_) {
      throw StateError('Could not sign the App Store Connect API token.');
    }
    final request = http.Request(
      method,
      Uri.https('api.appstoreconnect.apple.com', path, query),
    )..headers['Authorization'] = 'Bearer $token';
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    final response = await _send(request, action, timeout, apiToken: token);
    try {
      final body = jsonDecode(response.body);
      if (body is Map<String, dynamic>) return body;
    } on FormatException {
      // Raw responses may contain private request data.
    }
    throw StateError('App Store Connect returned an invalid $action response.');
  }

  Stream<Map<String, dynamic>> listResources(
    String type,
    String action, {
    required Map<String, String> query,
  }) async* {
    final seenCursors = <String>{};
    String? cursor;
    while (true) {
      final page = await request(
        'GET',
        '/v1/$type',
        action,
        query: {...query, 'limit': '200', 'cursor': ?cursor},
      );
      final items = page['data'];
      if (items is! List) {
        throw StateError('Invalid App Store Connect $type list.');
      }
      for (final item in items) {
        yield appStoreResource(item, type);
      }
      final next = page['links']?['next'];
      if (next == null) return;
      // Keep the original endpoint and filters when following Apple's cursor.
      cursor = next is String
          ? Uri.tryParse(next)?.queryParameters['cursor']
          : null;
      if (cursor == null || cursor.isEmpty || !seenCursors.add(cursor)) {
        throw StateError('Invalid App Store Connect $type pagination.');
      }
    }
  }

  Future<void> uploadPart({
    required File ipa,
    required Uri uri,
    required int offset,
    required int length,
    required Map<String, String> headers,
    required Duration timeout,
  }) async {
    // Storage URLs use Apple's upload headers, never the App Store API JWT.
    await _send(
      _IpaPartRequest(uri, ipa, offset, length)..headers.addAll(headers),
      'upload IPA bytes',
      timeout,
    );
  }

  Future<http.Response> _send(
    http.BaseRequest request,
    String action,
    Duration timeout, {
    String? apiToken,
  }) async {
    request.followRedirects = false;
    final http.Response response;
    try {
      response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(timeout);
    } on TimeoutException {
      throw TimeoutException('App Store Connect $action timed out.');
    } catch (_) {
      // Avoid logging JWTs, signed upload URLs, or response bodies.
      throw StateError('App Store Connect $action request failed.');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      // Only authenticated JSON API requests return App Store Connect errors.
      // A storage response can echo private upload headers or a signed URL.
      throw AppStoreConnectHttpException(
        action,
        response.statusCode,
        details: apiToken == null
            ? ''
            : _errorSummary(response.bodyBytes, apiToken),
      );
    }
    return response;
  }

  String _errorSummary(List<int> bytes, String token) {
    if (bytes.length > 64 * 1024) return '';
    final Object? body;
    try {
      body = jsonDecode(utf8.decode(bytes));
    } on FormatException {
      return '';
    }
    if (body is! Map || body['errors'] is! List) return '';

    String safeText(String text) {
      if (text.contains('PRIVATE KEY-----')) return '[REDACTED]';
      for (final secret in [
        token,
        _keys.privateKeyBase64,
        _keys.issuerId,
        _keys.keyId,
      ]) {
        text = text.replaceAll(secret, '[REDACTED]');
      }
      text = text
          .replaceAll(_credentialsOrUrl, '[REDACTED]')
          .replaceAll(RegExp(r'[\x00-\x20\x7f-\x9f\u2028\u2029]+'), ' ')
          .trim();
      return text.length > 512 ? '${text.substring(0, 512)}…' : text;
    }

    final summaries = <String>[];
    for (final error in (body['errors'] as List).whereType<Map>()) {
      final code = error['code'];
      if (code is! String || !_errorCode.hasMatch(code)) continue;
      summaries.add(
        [
          '[${safeText(code)}]',
          for (final field in ['title', 'detail'])
            if (error[field] case final String value
                when value.trim().isNotEmpty)
              safeText(value),
        ].join(' '),
      );
      if (summaries.length == 5) break;
    }
    return summaries.join(' | ');
  }

  void close() => _client.close();
}

final _errorCode = RegExp(r'^[A-Z0-9][A-Z0-9._-]{0,99}$');
final _credentialsOrUrl = RegExp(
  r'''https?://[^\s<>"']+|\bBearer\s+[\w.~+/=-]+|\beyJ[\w-]+\.[\w-]+\.[\w-]+''',
  caseSensitive: false,
);

class AppStoreConnectHttpException extends HttpException {
  AppStoreConnectHttpException(
    String action,
    this.statusCode, {
    String details = '',
  }) : super(
         'App Store Connect $action failed (HTTP $statusCode). $details'
             .trimRight(),
       );

  final int statusCode;
}

bool isAppStoreResourceId(String id) => RegExp(r'^[a-zA-Z0-9-]+$').hasMatch(id);

Map<String, dynamic> appStoreResource(Object? data, String type, {String? id}) {
  if (data is Map<String, dynamic> &&
      data['type'] == type &&
      data['id'] is String &&
      isAppStoreResourceId(data['id'] as String) &&
      (id == null || data['id'] == id)) {
    return data;
  }
  throw StateError('App Store Connect returned an invalid $type resource.');
}

ECPrivateKey _decodeKey(AppStoreConnectKeys keys) {
  if (keys.issuerId.trim().isEmpty || keys.keyId.trim().isEmpty) {
    throw ArgumentError('App Store Connect issuerId and keyId are required.');
  }
  try {
    final key = ECPrivateKey(utf8.decode(base64Decode(keys.privateKeyBase64)));
    if (key.toJWK()['crv'] == 'P-256') return key;
  } catch (_) {
    // Key parsing errors can contain the supplied secret.
  }
  throw const FormatException(
    'App Store Connect privateKeyBase64 must contain a Base64-encoded '
    'P-256 private key.',
  );
}

class _IpaPartRequest extends http.BaseRequest {
  _IpaPartRequest(Uri uri, this.ipa, this.offset, int length)
    : super('PUT', uri) {
    contentLength = length;
  }

  final File ipa;
  final int offset;

  @override
  http.ByteStream finalize() {
    super.finalize();
    return http.ByteStream(ipa.openRead(offset, offset + contentLength!));
  }
}
