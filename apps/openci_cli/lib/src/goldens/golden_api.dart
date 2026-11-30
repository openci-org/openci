import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../credential_store/credential_config.dart';
import '../functions/callable_api.dart';
import 'apply_result.dart';

class GoldenApi {
  GoldenApi(this.profile, this.client);
  final Future<AuthProfile> Function() profile;
  final http.Client client;

  Future<Map<String, dynamic>> call(Map<String, Object?> data) async {
    for (var attempt = 0; ; attempt++) {
      try {
        final response = await CallableApi(
          await profile(),
          'goldenUpdates',
          client: client,
        ).call(data);
        if (response.isSuccessful && response.body != null) {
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

  Uri _url(Object? value) {
    final uri = value is String ? Uri.tryParse(value) : null;
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host != 'storage.googleapis.com' ||
        uri.userInfo.isNotEmpty ||
        uri.port != 443) {
      throw const FormatException('Invalid golden storage URL.');
    }
    return uri;
  }

  Future<void> upload(Object? url, List<int> bytes) async {
    final request = http.Request('PUT', _url(url))
      ..followRedirects = false
      ..headers['x-goog-if-generation-match'] = '0'
      ..bodyBytes = bytes;
    final response = await client
        .send(request)
        .timeout(const Duration(minutes: 5));
    await response.stream.drain<void>().timeout(const Duration(seconds: 30));
    if (response.statusCode != 200 &&
        response.statusCode != 201 &&
        response.statusCode != 412) {
      throw HttpException(
        'Golden upload failed (HTTP ${response.statusCode}).',
      );
    }
  }

  Future<List<int>> download(Object? url) async {
    final request = http.Request('GET', _url(url))..followRedirects = false;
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
    return result.takeBytes();
  }
}
