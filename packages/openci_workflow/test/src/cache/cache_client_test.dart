import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openci_workflow/src/cache/cache_client.dart';
import 'package:test/test.dart';

const _endpoint = 'https://guest.example/event?event=cache&scope=pr';
const _environment = {
  'OPENCI_CACHE_URL': _endpoint,
  'OPENCI_CACHE_TOKEN': 'guest-token',
};
const _url =
    'https://account.r2.cloudflarestorage.com/cache/file'
    '?X-Amz-Credential=id%2Fauto&X-Amz-Signature=secret';
const _key = 'apk-test_v1:123';
final _digest = 'a' * 64;
final _headers = {
  'content-length': '123',
  'if-none-match': '*',
  'x-amz-meta-sha256': _digest,
};

void main() {
  final client = CacheClient.fromEnvironment(environment: _environment)!;
  late List<http.Request> requests;
  late MockClientHandler respond;

  setUp(() {
    requests = [];
    respond = (_) async => fail('Unexpected cache request');
  });

  Future<T> mock<T>(Future<T> Function() run) => http.runWithClient(
    run,
    () => MockClient((request) {
      requests.add(request);
      return respond(request);
    }),
  );

  void checkRequest(Map<String, Object> body) {
    final request = requests.single;
    expect(request.url.toString(), _endpoint);
    expect(request.method, 'POST');
    expect(request.followRedirects, isFalse);
    expect(request.headers['authorization'], 'Bearer guest-token');
    expect(request.headers['content-type'], startsWith('application/json'));
    expect(jsonDecode(request.body), body);
  }

  test('requires a configured HTTPS endpoint and a token', () {
    for (final environment in <Map<String, String>>[
      {},
      {'OPENCI_CACHE_URL': _endpoint},
      {'OPENCI_CACHE_TOKEN': 'guest-token'},
      {..._environment, 'OPENCI_CACHE_TOKEN': ' '},
      {..._environment, 'OPENCI_CACHE_TOKEN': 'invalid\r\ntoken'},
      {..._environment, 'OPENCI_CACHE_URL': 'https://guest.example:99999'},
      {..._environment, 'OPENCI_CACHE_URL': 'http://guest.example'},
      {..._environment, 'OPENCI_CACHE_URL': 'https://user@guest.example'},
      {..._environment, 'OPENCI_CACHE_URL': 'https://'},
    ]) {
      expect(CacheClient.fromEnvironment(environment: environment), isNull);
    }
  });

  test(
    'accepts only the configured Supabase endpoint and mobile bases',
    () async {
      const url = 'https://guest.example/functions/v1/build-cache';
      const environment = {
        'OPENCI_CACHE_TOKEN': 'test-token',
        'OPENCI_CACHE_BACKEND': 'supabase',
        'OPENCI_CACHE_URL': url,
      };
      for (final invalid in [
        {...environment, 'OPENCI_CACHE_BACKEND': 'unknown'},
        {...environment, 'OPENCI_CACHE_URL': '$url?bad'},
        {...environment, 'OPENCI_CACHE_URL': '$url/extra'},
        {
          ...environment,
          'OPENCI_CACHE_URL': url.replaceFirst('https:', 'http:'),
        },
      ]) {
        expect(CacheClient.fromEnvironment(environment: invalid), isNull);
      }
      final edge = CacheClient.fromEnvironment(environment: environment)!;
      await mock(() async {
        for (final key in [
          _key,
          'release-apk-v1-bad',
          'apksim-android-arm64-debug-v1-$_digest',
          'apksim-android-x64-debug-v1-bad',
          'ios-archive-v1-$_digest/',
        ]) {
          expect(await edge.requestRestore(key), isNull);
          expect(await edge.requestSave(key, size: 1, sha256: _digest), isNull);
        }
        final key = 'release-apk-v1-$_digest';
        expect(await edge.requestSave(key, size: 0, sha256: _digest), isNull);
        expect(await edge.requestSave(key, size: 1, sha256: 'bad'), isNull);
        final debug = 'apksim-android-x64-debug-v1-$_digest';
        expect((await edge.requestRestore(debug))?.method, 'GET');
        final save = await edge.requestSave(debug, size: 1, sha256: _digest);
        expect(save?.method, 'PUT');
        expect(save?.headers['x-openci-cache-key'], debug);
        final helper = 'lightning-helper-v1-$_digest';
        expect((await edge.requestRestore(helper))?.method, 'GET');
        expect(
          await edge.requestSave(helper, size: 1, sha256: _digest),
          isNull,
        );
      });
      expect(requests, isEmpty);
    },
  );

  test('requests a signed GET without sending credentials to R2', () async {
    respond = (_) async => _reply();
    final transfer = await mock(() => client.requestRestore(_key));
    checkRequest({'operation': 'restore', 'key': _key});
    expect(transfer!.method, 'GET');
    expect(transfer.url.toString(), _url);
    expect(transfer.headers, isEmpty);
    expect(transfer.toString(), isNot(contains('secret')));
  });

  test('requests a create-only PUT for the exact size and digest', () async {
    respond = (_) async => _reply(method: 'PUT', headers: _headers);
    final transfer = await mock(
      () => client.requestSave(_key, size: 123, sha256: _digest),
    );
    checkRequest({
      'operation': 'save',
      'key': _key,
      'size': 123,
      'sha256': _digest,
    });
    expect(transfer!.method, 'PUT');
    expect(transfer.url.toString(), _url);
    expect(transfer.headers, _headers);
  });

  test(
    'rejects invalid keys, sizes and digests before contacting the guest',
    () async {
      await mock(() async {
        for (final key in ['', '../file', '-key', 'a' * 257]) {
          expect(await client.requestRestore(key), isNull);
        }
        for (final size in [0, 256 * 1024 * 1024 + 1]) {
          expect(
            await client.requestSave(_key, size: size, sha256: _digest),
            isNull,
          );
        }
        expect(
          await client.requestSave(_key, size: 1, sha256: 'A' * 64),
          isNull,
        );
      });
      expect(requests, isEmpty);
    },
  );

  test(
    'treats failures and unexpected transfer instructions as unavailable',
    () async {
      for (final response in [
        http.Response('guest-token', 403),
        http.Response('', 410),
        http.Response('unavailable', 503),
        http.Response('not json', 200),
        http.Response('[]', 200),
        _reply(status: 307),
        _reply(method: 'PUT'),
        _reply(url: _url.replaceFirst('https:', 'http:')),
        _reply(url: _url.replaceFirst('.com/', '.com.example/')),
        _reply(url: _url.split('?').first),
        _reply(headers: {'Authorization': 'Bearer guest-token'}),
      ]) {
        respond = (_) async => response;
        expect(await mock(() => client.requestRestore(_key)), isNull);
      }
    },
  );

  test('rejects missing or altered PUT preconditions', () async {
    for (final headers in [
      <String, String>{},
      {..._headers, 'content-length': '124'},
      {..._headers, 'x-amz-meta-sha256': 'b' * 64},
      {..._headers, 'if-none-match': 'other'},
    ]) {
      respond = (_) async => _reply(method: 'PUT', headers: headers);
      expect(
        await mock(() => client.requestSave(_key, size: 123, sha256: _digest)),
        isNull,
      );
    }
  });

  test('bounds the wait and keeps transport errors private', () async {
    respond = (_) async => throw http.ClientException(_url);
    expect(await mock(() => client.requestRestore(_key)), isNull);

    final slow = CacheClient.fromEnvironment(
      environment: _environment,
      requestTimeout: Duration.zero,
    )!;
    respond = (_) => Completer<http.Response>().future;
    expect(await mock(() => slow.requestRestore(_key)), isNull);
  });
}

http.Response _reply({
  String method = 'GET',
  String url = _url,
  Map<String, String> headers = const {},
  int status = 200,
}) => http.Response(
  jsonEncode({'method': method, 'url': url, 'headers': headers}),
  status,
);
