import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../auth/supabase_api.dart';
import '../credential_store/credential_config.dart';
import '../functions/function_response.dart';
import 'apply_result.dart';

class GoldenApi {
  GoldenApi(this.profile, this.client);
  final Future<AuthProfile> Function() profile;
  final http.Client client;
  static const _endpoint = '/functions/v1/build-artifacts';

  Future<FunctionResponse> _call(Map<String, Object?> data) async {
    final active = await profile();
    final api = SupabaseApi(
      active,
      client,
      timeout: const Duration(seconds: 65),
    );
    try {
      final result = await api.request(_endpoint, body: data);
      return FunctionResponse(200, result as Map<String, dynamic>);
    } on SupabaseRequestException catch (error) {
      return FunctionResponse(error.status, null);
    }
  }

  Future<Map<String, dynamic>> call(Map<String, Object?> data) async {
    for (var attempt = 0; ; attempt++) {
      try {
        final response = await _call(data);
        if (response.isSuccessful && response.body != null) {
          if (response.body!['status'] == 'CARD_REQUIRED') {
            throw const FormatException(
              'Set up billing for the active team, then rerun the command.',
            );
          }
          return response.body!;
        }
        if (response.statusCode == 401) {
          throw const FormatException('Sign in with openci login.');
        }
        if (response.statusCode == 403) {
          throw const FormatException(
            'Access denied for this team and repository.',
          );
        }
        if (response.statusCode == 404 && data['action'] == 'status') {
          return {'status': 'EXPIRED'};
        }
        if (response.statusCode < 500) {
          throw FormatException(
            'Golden request failed (HTTP ${response.statusCode}).',
          );
        }
        throw const HttpException(
          'OpenCI could not process the golden request.',
        );
      } on Object catch (error) {
        if (error is! HttpException &&
            error is! http.ClientException &&
            error is! TimeoutException &&
            error is! SocketException) {
          rethrow;
        }
        if (attempt == 2) {
          throw const HttpException(
            'OpenCI connection interrupted. Rerun openci --update-goldens to resume.',
          );
        }
        await Future<void>.delayed(Duration(seconds: attempt + 1));
      }
    }
  }

  Future<http.Request> _transfer(String method, Object? value) async {
    final active = await profile();
    if (value is! String ||
        !RegExp(
          r'^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$',
        ).hasMatch(value)) {
      throw const FormatException('Invalid golden artifact ID.');
    }
    final uri = supabaseUri(
      active,
      _endpoint,
    ).replace(queryParameters: {'file': value});
    return http.Request(method, uri)
      ..followRedirects = false
      ..headers.addAll({
        'apikey': active.supabasePublishableKey!,
        'Authorization': 'Bearer ${active.token}',
      });
  }

  Future<void> upload(Object? artifactId, List<int> bytes) async {
    final request = await _transfer('PUT', artifactId);
    request.headers['x-genuineci-sha256'] = sha256.convert(bytes).toString();
    request.bodyBytes = bytes;
    final response = await client
        .send(request)
        .timeout(const Duration(minutes: 5));
    await response.stream.drain<void>().timeout(const Duration(seconds: 30));
    if (response.statusCode != 200 &&
        response.statusCode != 201 &&
        response.statusCode != 204) {
      throw HttpException(
        'Golden upload failed (HTTP ${response.statusCode}).',
      );
    }
  }

  Future<List<int>> download(Object? artifactId) async {
    final request = await _transfer('GET', artifactId);
    final response = await client
        .send(request)
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200 ||
        (response.contentLength ?? 0) > maxGoldenResultBytes) {
      throw const HttpException('Golden result unavailable or too large.');
    }
    final result = BytesBuilder(copy: false);
    await for (final chunk in response.stream.timeout(
      const Duration(seconds: 30),
    )) {
      if (result.length + chunk.length > maxGoldenResultBytes) {
        throw const FormatException('Golden result too large.');
      }
      result.add(chunk);
    }
    final bytes = result.takeBytes();
    if (response.headers['x-genuineci-sha256'] !=
        sha256.convert(bytes).toString()) {
      throw const FormatException('Invalid golden result checksum.');
    }
    return bytes;
  }
}
