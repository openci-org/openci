import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// Only the guest endpoint receives the workflow bearer token.
final class CacheClient {
  CacheClient._(this._endpoint, this._token, this._timeout, this.usesSupabase);

  final Uri _endpoint;
  final String _token;
  final Duration _timeout;
  final bool usesSupabase;

  static const maxSize = 256 * 1024 * 1024;
  static final _key = RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_.:-]{0,255}$');
  static final _digest = RegExp(r'^[a-f0-9]{64}$');
  static final _mobileBase = RegExp(
    r'^(?:release-apk|apksim-android-x64-debug|ios-archive)-v1-[a-f0-9]{64}$',
  );
  static final _helper = RegExp(r'^lightning-helper-v1-[a-f0-9]{64}$');

  static bool isValidKey(String key) => _key.hasMatch(key);

  static CacheClient? fromEnvironment({
    Map<String, String>? environment,
    Duration requestTimeout = const Duration(seconds: 10),
  }) {
    final env = environment ?? Platform.environment;
    final url = _httpsUrl(env['OPENCI_CACHE_URL']);
    final token = env['OPENCI_CACHE_TOKEN'];
    if (url == null || token == null || !RegExp(r'^[!-~]+$').hasMatch(token)) {
      return null;
    }
    final backend = env['OPENCI_CACHE_BACKEND'];
    if (backend != null &&
        (backend != 'supabase' ||
            url.path != '/functions/v1/build-cache' ||
            url.hasQuery)) {
      return null;
    }
    return CacheClient._(url, token, requestTimeout, backend == 'supabase');
  }

  Future<SignedCacheRequest?> requestRestore(String key) => _request(key);

  Future<SignedCacheRequest?> requestSave(
    String key, {
    required int size,
    required String sha256,
  }) => _request(key, upload: (size: size, sha256: sha256));

  Future<SignedCacheRequest?> _request(
    String key, {
    ({int size, String sha256})? upload,
  }) async {
    if (!isValidKey(key)) return null;
    if (upload != null &&
        (upload.size < 1 ||
            upload.size > maxSize ||
            !_digest.hasMatch(upload.sha256))) {
      return null;
    }

    final method = upload == null ? 'GET' : 'PUT';
    final headers = <String, String>{
      if (upload != null) ...{
        'content-length': upload.size.toString(),
        'if-none-match': '*',
        'x-amz-meta-sha256': upload.sha256,
      },
    };
    // The Edge Function streams the object itself. Never forward the bearer
    // to a URL supplied by a response or redirect.
    if (usesSupabase) {
      if (!_mobileBase.hasMatch(key) &&
          !(upload == null && _helper.hasMatch(key))) {
        return null;
      }
      return SignedCacheRequest._(
        method,
        _endpoint,
        Map.unmodifiable({
          'authorization': 'Bearer $_token',
          'x-openci-cache-key': key,
          if (upload != null) 'content-type': 'application/octet-stream',
          ...headers,
        }),
      );
    }

    final client = http.Client();
    try {
      final request = http.Request('POST', _endpoint)
        ..followRedirects = false
        ..headers['authorization'] = 'Bearer $_token'
        ..headers['content-type'] = 'application/json'
        ..body = jsonEncode({
          'operation': upload == null ? 'restore' : 'save',
          'key': key,
          'size': ?upload?.size,
          'sha256': ?upload?.sha256,
        });
      final response = await client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(_timeout);
      if (response.statusCode != 200) return null;

      final body = jsonDecode(utf8.decode(response.bodyBytes));
      if (body is! Map || body['headers'] is! Map) return null;
      final url = _httpsUrl(body['url']);
      if (body['method'] != method ||
          url == null ||
          !url.host.endsWith('.r2.cloudflarestorage.com') ||
          url.port != 443 ||
          (url.queryParameters['X-Amz-Signature'] ?? '').isEmpty) {
        return null;
      }

      // Restrict the second request to the signed metadata and create-only PUT.
      final signed = body['headers'] as Map;
      if (signed.length != headers.length ||
          headers.entries.any((entry) => signed[entry.key] != entry.value)) {
        return null;
      }
      return SignedCacheRequest._(method, url, Map.unmodifiable(headers));
    } on Exception {
      // Transport and decoding errors may contain credentials or signed URLs.
      return null;
    } finally {
      client.close();
    }
  }
}

Uri? _httpsUrl(Object? value) {
  if (value is! String) return null;
  final url = Uri.tryParse(value);
  if (url == null ||
      url.scheme != 'https' ||
      url.host.isEmpty ||
      url.port < 1 ||
      url.port > 65535 ||
      url.userInfo.isNotEmpty ||
      url.hasFragment) {
    return null;
  }
  return url;
}

/// Keep the signed URL out of the default string representation.
final class SignedCacheRequest {
  const SignedCacheRequest._(this.method, this.url, this.headers);

  final String method;
  final Uri url;
  final Map<String, String> headers;
}
