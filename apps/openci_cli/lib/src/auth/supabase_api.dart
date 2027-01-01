import 'dart:convert';

import 'package:http/http.dart' as http;

import '../credential_store/credential_config.dart';

class SupabaseRequestException implements Exception {
  const SupabaseRequestException(this.status);
  final int status;
}

/// Revalidate saved profiles before sending bearer tokens or secret values.
Uri supabaseUri(AuthProfile profile, String path) {
  final base = Uri.tryParse(profile.serverUrl);
  if (!profile.isSupabase ||
      base == null ||
      base.host.isEmpty ||
      base.userInfo.isNotEmpty ||
      base.hasQuery ||
      base.hasFragment ||
      (base.scheme != 'https' &&
          !(base.scheme == 'http' &&
              const {'localhost', '127.0.0.1', '::1'}.contains(base.host))) ||
      !RegExp(
        r'^sb_publishable_[a-zA-Z0-9_-]+$',
      ).hasMatch(profile.supabasePublishableKey ?? '')) {
    throw const FormatException('Invalid Supabase URL or publishable key.');
  }
  return base.replace(path: base.path.replaceFirst(RegExp(r'/+$'), '') + path);
}

class SupabaseApi {
  SupabaseApi(
    this.profile,
    this.client, {
    this.timeout = const Duration(seconds: 20),
  });

  final AuthProfile profile;
  final http.Client client;
  final Duration timeout;

  void dispose() => client.close();

  Future<dynamic> request(
    String path, {
    Map<String, Object?>? body,
    Map<String, String>? query,
  }) async {
    final uri = supabaseUri(profile, path).replace(queryParameters: query);
    final isAuth = path.startsWith('/auth/v1/');
    if (!isAuth && profile.token.trim().isEmpty) {
      throw const SupabaseRequestException(401);
    }
    final request = http.Request(body == null ? 'GET' : 'POST', uri)
      ..followRedirects = false
      ..headers.addAll({
        'apikey': profile.supabasePublishableKey!,
        if (!isAuth) 'Authorization': 'Bearer ${profile.token}',
        'Content-Type': 'application/json; charset=utf-8',
      });
    if (body != null) request.body = jsonEncode(body);
    final response = await client
        .send(request)
        .then(http.Response.fromStream)
        .timeout(timeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      // Untrusted error bodies can include submitted credentials.
      throw SupabaseRequestException(response.statusCode);
    }
    if (response.bodyBytes.isEmpty) return null;
    return jsonDecode(utf8.decode(response.bodyBytes));
  }

  Future<void> sendOtp(String email) async {
    await request('/auth/v1/otp', body: {'email': email, 'create_user': true});
  }

  Future<AuthProfile> verifyOtp(String email, String code) async => _session(
    await request(
      '/auth/v1/verify',
      body: {'type': 'email', 'email': email, 'token': code},
    ),
  );

  Future<AuthProfile> refresh() async {
    if (profile.refreshToken.trim().isEmpty) {
      throw const SupabaseRequestException(401);
    }
    return _session(
      await request(
        '/auth/v1/token',
        query: {'grant_type': 'refresh_token'},
        body: {'refresh_token': profile.refreshToken},
      ),
    );
  }

  AuthProfile _session(Object? response) {
    if (response
        case {
          'access_token': final String access,
          'refresh_token': final String refresh,
          'expires_in': final int seconds,
        }
        when access.trim().isNotEmpty &&
            refresh.trim().isNotEmpty &&
            seconds > 0) {
      return profile.copyWith(
        token: access,
        refreshToken: refresh,
        expiresAt: DateTime.now().toUtc().add(Duration(seconds: seconds)),
      );
    }
    throw const SupabaseRequestException(401);
  }
}
