import 'dart:convert';
import 'dart:io';

import 'compose.dart';
import 'settings.dart';

Future<void> buckets() async {
  for (final name in ['genuineci-lightning', 'genuineci-artifacts']) {
    final token = readEnv('storage')['SERVICE_KEY']!;
    if (!RegExp(r'^[A-Za-z0-9._-]+$').hasMatch(token)) {
      throw StateError('Invalid Storage token');
    }
    // Storage remains on the private network. Never include its key in argv.
    Future<String> request(List<String> args) => run(
      'docker',
      [
        ...compose,
        'exec',
        '-T',
        'db',
        'curl',
        '--silent',
        '--show-error',
        '--max-time',
        '15',
        '--config',
        '-',
        ...args,
      ],
      input: 'header = "Authorization: Bearer $token"\n',
      confidential: true,
    );
    final existing = await request([
      '--output',
      '/dev/null',
      '--write-out',
      '%{http_code}',
      'http://storage:5000/bucket/$name',
    ]);
    if (existing == '404' || existing == '400') {
      await request([
        '--fail',
        '-H',
        'Content-Type: application/json',
        '--data',
        jsonEncode({
          'id': name,
          'name': name,
          'public': false,
          'file_size_limit': 268435456,
        }),
        'http://storage:5000/bucket',
      ]);
    }
    final config = jsonDecode(
      await request(['--fail', 'http://storage:5000/bucket/$name']),
    );
    if (config['id'] != name ||
        config['public'] != false ||
        config['file_size_limit'].toString() != '268435456') {
      throw StateError('Unexpected private bucket settings for $name');
    }
  }
}

Future<void> probeGateway() async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  final port = int.parse(host['KONG_HTTP_PORT']!);
  final key = readEnv('kong')['SUPABASE_PUBLISHABLE_KEY']!;
  try {
    for (final row in [
      ('/', false, 200),
      ('/auth/v1/settings', true, 200),
      ('/rest/v1/teams?limit=0', false, 401),
      ('/rest/v1/teams?select=id&limit=0', true, 200),
      ('/functions/v1/github-webhook', false, 405),
      (
        '/functions/v1/github-app/callback?state=w-${'a' * 43}&error=access_denied',
        false,
        302,
      ),
      ('/functions/v1/build-worker', false, 404),
      ('/functions/v1/build-artifacts', false, 401),
      ('/storage/v1/object', false, 404),
    ]) {
      final req = await client.getUrl(
        Uri.parse('http://127.0.0.1:$port${row.$1}'),
      );
      req.followRedirects = false;
      if (row.$2) req.headers.set('apikey', key);
      final response = await req.close().timeout(const Duration(seconds: 8));
      await response.drain<void>().timeout(const Duration(seconds: 8));
      if (row.$3 == 302) {
        final callback = Uri.parse(response.headers.value('location') ?? '');
        final expected =
            host['DASHBOARD_WEB_ORIGIN'] ?? host['DASHBOARD_ORIGIN'];
        if (callback.origin != expected ||
            callback.path != '/github-auth.html') {
          throw StateError('Unexpected GitHub OAuth return origin');
        }
      }
      if (response.statusCode != row.$3) {
        throw StateError(
          'Gateway returned ${response.statusCode} for ${row.$1}',
        );
      }
    }
    final socket = await WebSocket.connect(
      'ws://127.0.0.1:$port/realtime/v1/websocket?apikey=$key&vsn=1.0.0',
      customClient: client,
    ).timeout(const Duration(seconds: 8));
    await socket.close().timeout(const Duration(seconds: 5));
  } finally {
    client.close(force: true);
  }
}

Future<void> verifyHost({bool active = true}) async {
  final services = (await dc([
    'ps',
    '--services',
    '--status',
    'running',
  ])).split('\n').toSet();
  final expected = (await dc(['config', '--services'])).split('\n').toSet();
  final missing = expected.difference(services);
  if (missing.isNotEmpty) {
    throw StateError('Services down: ${missing.join(', ')}');
  }
  final disk = await dc([
    'exec',
    '-T',
    'db',
    'df',
    '-Pk',
    '/var/lib/postgresql/data',
  ]);
  final used = int.parse(RegExp(r'(\d+)%').firstMatch(disk)![1]!);
  stdout.writeln('Database filesystem used: $used%');
  if (used >= 90) throw StateError('Database storage near capacity');
  await check(active: active);
  await probeGateway();
}

Future<void> deploy() async {
  checkGitHubServices(gitHubServices());
  await dc(['config', '-q']);
  await dc(['build', 'planner']);
  await drain();
  // Do not resume queue dispatch on a partial migration or bad release.
  await migrate();
  await dc([
    'up',
    '-d',
    '--no-build',
    '--force-recreate',
    '--no-deps',
    'auth',
    'rest',
    'realtime',
    'storage',
    'dashboard',
    'dashboard-api',
    'github-webhook',
    'planner',
    'build-runtime',
    'kong',
  ]);
  for (var i = 0; ; i++) {
    try {
      await buckets();
      await verifyHost(active: false);
      break;
    } catch (_) {
      if (i == 20) rethrow;
      await Future<void>.delayed(const Duration(seconds: 3));
    }
  }
  await activate();
  await verifyHost();
}
