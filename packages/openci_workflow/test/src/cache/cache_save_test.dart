import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openci_workflow/src/cache/cache_client.dart';
import 'package:openci_workflow/src/cache/cache_save.dart';
import 'package:test/test.dart';

const _url =
    'https://account.r2.cloudflarestorage.com/file?X-Amz-Signature=test';
const _key = 'base-v1';

void main() {
  final client = CacheClient.fromEnvironment(
    environment: const {
      'OPENCI_CACHE_URL': 'https://guest.example/event',
      'OPENCI_CACHE_TOKEN': 'test-token',
    },
  )!;
  late Directory directory;
  late File source;
  late List<http.Request> requests;
  late MockClientHandler upload;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('cache-save-test-');
    addTearDown(() => directory.delete(recursive: true));
    source = File('${directory.path}/base.apk');
    requests = [];
    upload = (_) async => http.Response('', 200);
  });

  Future<bool> save({
    CacheClient? backend,
    String key = _key,
    int guestStatus = 200,
    Future<void> Function()? beforeSigning,
    Duration timeout = const Duration(seconds: 5),
  }) => http.runWithClient(
    () => saveCacheFile(
      client: backend ?? client,
      key: key,
      source: source,
      timeout: timeout,
    ),
    () => MockClient((request) async {
      requests.add(request);
      if (request.method == 'PUT') return upload(request);
      await beforeSigning?.call();
      final body = jsonDecode(request.body);
      return http.Response(
        jsonEncode({
          'method': 'PUT',
          'url': _url,
          'headers': {
            'content-length': body['size'].toString(),
            'if-none-match': '*',
            'x-amz-meta-sha256': body['sha256'],
          },
        }),
        guestStatus,
      );
    }),
  );

  test(
    'uploads a create-only Supabase PUT without a signing request',
    () async {
      const url = 'https://guest.example/functions/v1/build-cache';
      final edge = CacheClient.fromEnvironment(
        environment: const {
          'OPENCI_CACHE_BACKEND': 'supabase',
          'OPENCI_CACHE_URL': url,
          'OPENCI_CACHE_TOKEN': 'test-token',
        },
      );
      final key = 'release-apk-v1-${'a' * 64}';
      const bytes = [0, 255, 2, 3];
      await source.writeAsBytes(bytes);
      expect(await save(backend: edge, key: key), isTrue);
      final put = requests.single;
      expect(put.url.toString(), url);
      expect(put.method, 'PUT');
      expect(put.followRedirects, isFalse);
      expect(put.headers, {
        'authorization': 'Bearer test-token',
        'x-openci-cache-key': key,
        'content-type': 'application/octet-stream',
        'content-length': '4',
        'if-none-match': '*',
        'x-amz-meta-sha256': sha256.convert(bytes).toString(),
      });
      expect(put.bodyBytes, bytes);
      upload = (_) async => http.Response('', 412);
      expect(await save(backend: edge, key: key), isFalse);
    },
  );

  test('signs and uploads the same bytes even if the source changes', () async {
    final bytes = List.generate(150000, (i) => i % 256);
    final digest = sha256.convert(bytes).toString();
    await source.writeAsBytes(bytes);
    expect(
      await save(
        beforeSigning: () async {
          await source.writeAsString('replacement');
        },
      ),
      isTrue,
    );
    expect(requests.map((request) => request.method), ['POST', 'PUT']);
    expect(jsonDecode(requests.first.body), {
      'operation': 'save',
      'key': _key,
      'size': bytes.length,
      'sha256': digest,
    });
    final put = requests.last;
    expect(put.url.toString(), _url);
    expect(put.followRedirects, isFalse);
    expect(put.headers, {
      'content-length': bytes.length.toString(),
      'if-none-match': '*',
      'x-amz-meta-sha256': digest,
    });
    expect(put.bodyBytes, bytes);
    expect(await source.readAsString(), 'replacement');
  });

  test('skips missing, empty, oversized and non-regular files', () async {
    expect(await save(), isFalse);
    await source.create();
    expect(await save(), isFalse);
    final handle = await source.open(mode: FileMode.write);
    await handle.truncate(CacheClient.maxSize + 1);
    await handle.close();
    expect(await save(), isFalse);
    await source.delete();
    final target = await File('${directory.path}/other').writeAsString('data');
    final link = await Link(source.path).create(target.path);
    expect(await save(), isFalse);
    await link.delete();
    await Directory(source.path).create();
    expect(await save(), isFalse);
    expect(requests, isEmpty);
  });

  test('does not upload for invalid keys or unavailable signatures', () async {
    await source.writeAsString('data');
    expect(await save(key: '../invalid'), isFalse);
    expect(requests, isEmpty);
    expect(await save(guestStatus: 410), isFalse);
    expect(requests.single.method, 'POST');
  });

  test('keeps the first write on a collision without retrying', () async {
    await source.writeAsString('data');
    upload = (_) async => http.Response('', 412);
    expect(await save(), isFalse);
    expect(requests.map((request) => request.method), ['POST', 'PUT']);
    expect(requests.last.headers['if-none-match'], '*');
  });

  test('skips redirects, outages and timeouts', () async {
    await source.writeAsString('data');
    for (final status in [307, 403, 503]) {
      upload = (_) async => http.Response(_url, status);
      expect(await save(), isFalse);
    }
    upload = (_) async => throw http.ClientException(_url);
    expect(await save(), isFalse);
    upload = (_) => Completer<http.Response>().future;
    expect(await save(timeout: const Duration(milliseconds: 15)), isFalse);
    expect(await source.readAsString(), 'data');
  });
}
