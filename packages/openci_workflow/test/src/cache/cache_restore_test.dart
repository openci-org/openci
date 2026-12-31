import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openci_workflow/src/cache/cache_client.dart';
import 'package:openci_workflow/src/cache/cache_restore.dart';
import 'package:test/test.dart';

const _url =
    'https://account.r2.cloudflarestorage.com/file?X-Amz-Signature=test';
const _bytes = [0, 255, 2, 3];
final _headers = {
  'content-length': '4',
  'x-amz-meta-sha256': sha256.convert(_bytes).toString(),
};

void main() {
  final client = CacheClient.fromEnvironment(
    environment: const {
      'OPENCI_CACHE_URL': 'https://guest.example/event',
      'OPENCI_CACHE_TOKEN': 'test-token',
    },
  )!;
  late Directory directory;
  late File destination;
  late List<http.BaseRequest> requests;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('cache-restore-test-');
    addTearDown(() => directory.delete(recursive: true));
    destination = File('${directory.path}/base.apk');
    requests = [];
  });

  Future<bool> restore({
    CacheClient? backend,
    String key = 'base-v1',
    int status = 200,
    int guestStatus = 200,
    Map<String, String>? headers,
    Stream<List<int>>? body,
    Duration timeout = const Duration(seconds: 5),
  }) => http.runWithClient(
    () => restoreCacheFile(
      client: backend ?? client,
      key: key,
      destination: destination,
      timeout: timeout,
    ),
    () => MockClient.streaming((request, _) async {
      requests.add(request);
      if (request.method == 'POST') {
        final reply = jsonEncode({'method': 'GET', 'url': _url, 'headers': {}});
        return http.StreamedResponse(
          Stream.value(utf8.encode(reply)),
          guestStatus,
        );
      }
      return http.StreamedResponse(
        body ?? Stream.value(_bytes),
        status,
        headers: headers ?? _headers,
      );
    }),
  );

  test(
    'verifies a chunked Supabase GET from the configured endpoint',
    () async {
      const url = 'https://guest.example/functions/v1/build-cache';
      final edge = CacheClient.fromEnvironment(
        environment: const {
          'OPENCI_CACHE_BACKEND': 'supabase',
          'OPENCI_CACHE_URL': url,
          'OPENCI_CACHE_TOKEN': 'test-token',
        },
      );
      final key = 'ios-archive-v1-${'a' * 64}';
      final headers = {..._headers, 'x-openci-cache-size': '4'}
        ..remove('content-length');
      Future<bool> get() => restore(backend: edge, key: key, headers: headers);
      expect(await get(), isTrue);
      expect(await destination.readAsBytes(), _bytes);
      final request = requests.single;
      expect(request.url.toString(), url);
      expect(request.method, 'GET');
      expect(request.followRedirects, isFalse);
      expect(request.headers['authorization'], 'Bearer test-token');
      expect(request.headers['x-openci-cache-key'], key);
      // R2 still requires content-length.
      expect(await restore(headers: headers), isFalse);
      headers['x-openci-cache-size'] = '3';
      expect(await get(), isFalse);
      headers['x-openci-cache-size'] = '4';
      headers['x-amz-meta-sha256'] = 'b' * 64;
      expect(await get(), isFalse);
      expect(await destination.readAsBytes(), _bytes);
    },
  );

  test(
    'streams a signed GET into a new directory without the bearer',
    () async {
      destination = File('${directory.path}/nested/base.apk');
      expect(await restore(), isTrue);
      expect(await destination.readAsBytes(), _bytes);
      expect(requests.map((request) => request.method), ['POST', 'GET']);
      final get = requests.last;
      expect(get.url.toString(), _url);
      expect(get.followRedirects, isFalse);
      expect(get.headers, isNot(contains('authorization')));
      expect(await destination.parent.list().length, 1);
    },
  );

  test(
    'replaces an existing file only after the final chunk verifies',
    () async {
      await destination.writeAsString('old');
      Stream<List<int>> chunks() async* {
        yield _bytes.sublist(0, 2);
        expect(await destination.readAsString(), 'old');
        yield _bytes.sublist(2);
      }

      expect(await restore(body: chunks()), isTrue);
      expect(await destination.readAsBytes(), _bytes);
      expect(await directory.list().length, 1);
    },
  );

  test('misses without creating a file on guest or R2 errors', () async {
    expect(await restore(guestStatus: 403), isFalse);
    expect(requests, hasLength(1));
    for (final status in [206, 302, 404, 500]) {
      expect(await restore(status: status), isFalse);
    }
    expect(await directory.list().isEmpty, isTrue);
  });

  test('requires bounded length and matching digest and byte count', () async {
    await destination.writeAsString('old');
    for (final headers in [
      <String, String>{},
      {'content-length': '4'},
      {'x-amz-meta-sha256': _headers['x-amz-meta-sha256']!},
      {..._headers, 'content-length': '0'},
      {..._headers, 'content-length': '268435457'},
      {..._headers, 'content-length': '3'},
      {..._headers, 'content-length': '5'},
      {..._headers, 'x-amz-meta-sha256': 'a' * 64},
    ]) {
      expect(await restore(headers: headers), isFalse);
      expect(await destination.readAsString(), 'old');
      expect(await directory.list().length, 1);
    }
  });

  test('cleans up interrupted and stalled downloads', () async {
    Stream<List<int>> interrupted() async* {
      yield [1];
      throw http.ClientException(_url);
    }

    await destination.writeAsString('old');
    expect(await restore(body: interrupted()), isFalse);
    final stalled = StreamController<List<int>>();
    addTearDown(stalled.close);
    expect(
      await restore(body: stalled.stream, timeout: Duration.zero),
      isFalse,
    );
    expect(stalled.hasListener, isFalse);
    expect(await destination.readAsString(), 'old');
    expect(await directory.list().length, 1);
  });

  test(
    'keeps a directory in place if the destination cannot be replaced',
    () async {
      await Directory(destination.path).create();
      expect(await restore(), isFalse);
      expect(await Directory(destination.path).exists(), isTrue);
      expect(await directory.list().length, 1);
    },
  );
}
