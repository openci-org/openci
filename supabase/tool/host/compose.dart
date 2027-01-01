import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'settings.dart';

Future<String> run(
  String tool,
  List<String> args, {
  String input = '',
  bool confidential = false,
}) async {
  final p = await Process.start(tool, args);
  final out = p.stdout.transform(utf8.decoder).join();
  final err = p.stderr.transform(utf8.decoder).join();
  p.stdin.write(input);
  await p.stdin.close();
  final result = await out;
  final error = await err;
  if (await p.exitCode != 0) {
    throw StateError(
      confidential
          ? '$tool failed. Sensitive output suppressed.'
          : '$tool failed: ${error.trim()}',
    );
  }
  return result.trim();
}

final host = readEnv('host');
final project = host['COMPOSE_PROJECT_NAME']!;
final compose = [
  'compose',
  '--project-name',
  project,
  '--env-file',
  '.env.host',
  '-f',
  'runtime/compose.yaml',
  '--profile',
  'dashboard',
  '--profile',
  'lightning',
];
Future<String> dc(List<String> args) =>
    run('docker', [...compose, ...args], confidential: true);
Future<String> sql(String query, {bool admin = false, bool secret = false}) =>
    run(
      'docker',
      [
        ...compose,
        'exec',
        '-T',
        'db',
        'psql',
        '-XqAt',
        '-v',
        'ON_ERROR_STOP=1',
        '-U',
        admin ? 'supabase_admin' : 'postgres',
        '-d',
        'postgres',
      ],
      input: query,
      confidential: secret,
    );

Future<void> migrate() async {
  if (await sql("""
    select to_regclass('public.teams') is not null
       and to_regclass('genuineci_admin.applied') is null;
  """) ==
      't') {
    throw StateError(
      'Existing untracked installation. Reconcile schema first.',
    );
  }
  await sql('''
    create schema if not exists genuineci_admin;
    revoke all on schema genuineci_admin from public, anon, authenticated, service_role;
    create table if not exists genuineci_admin.applied(name text primary key, digest text not null);
  ''');
  final paths =
      Directory('migrations')
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.sql'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  final prior = (await sql(
    'select name,digest from genuineci_admin.applied order by name;',
  )).split('\n').where((e) => e.isNotEmpty).toList();
  if (paths.length < prior.length) throw StateError('Missing migrations');
  for (final (i, file) in paths.indexed) {
    final name = file.uri.pathSegments.last;
    if (!RegExp(r'^[0-9]+_[a-z0-9_]+\.sql$').hasMatch(name)) {
      throw StateError('Unexpected migration name');
    }
    final body = file.readAsStringSync();
    final hash = sha256.convert(utf8.encode(body)).toString();
    if (i < prior.length) {
      if (prior[i] != '$name|$hash') {
        throw StateError('Applied migration changed or reordered: $name');
      }
      continue;
    }
    stdout.writeln('Applying $name');
    await sql("""
      begin;
      set local lock_timeout='5s';
      $body
      insert into genuineci_admin.applied values ('$name','$hash');
      commit;
    """);
  }
  await sql("notify pgrst, 'reload schema';");
}

final volumes = [
  host['POSTGRES_DATA_VOLUME']!,
  host['POSTGRES_CONFIG_VOLUME']!,
  '${project}_lightning_data',
];

Future<void> createResources() async {
  final existing = (await run('docker', ['volume', 'ls', '-q'])).split('\n');
  if (volumes.any(existing.contains)) {
    throw StateError('Use a fresh project. Refusing to reuse volumes.');
  }
  await run('docker', ['network', 'create', host['SUPABASE_NETWORK']!]);
  for (final volume in volumes.take(2)) {
    await run('docker', ['volume', 'create', volume]);
  }
}

Future<void> initialize() async {
  await dc(['config', '-q']);
  await createResources();
  await dc(['up', '-d', '--wait', 'db']);
  final passwords = readEnv('passwords');
  final roles = StringBuffer();
  for (final role in [
    'postgres',
    'supabase_admin',
    'supabase_auth_admin',
    'authenticator',
    'supabase_storage_admin',
  ]) {
    final password = passwords[role]!;
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(password)) {
      throw StateError('Invalid generated password');
    }
    roles.writeln("alter role $role password '$password';");
  }
  for (final name in ['webhook', 'scheduler', ...logins.keys]) {
    final password = passwords['gc_$name']!;
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(password)) {
      throw StateError('Invalid generated password');
    }
    final flag = logins.containsKey(name) ? '' : 'bypassrls';
    roles.writeln(
      "create role gc_$name login noinherit $flag password '$password';",
    );
  }
  await sql(
    """
    begin;
    set local log_statement='none';
    set local log_min_error_statement='panic';
    $roles
    create schema if not exists _realtime authorization supabase_admin;
    commit;
  """,
    admin: true,
    secret: true,
  );
  // Auth upgrades the base image schema. The membership migrations expect
  // email_confirmed_at and must not race this first startup.
  await dc(['up', '-d', 'auth']);
  for (var i = 0; ; i++) {
    if (await sql(
          "select count(*) from information_schema.columns where table_schema='auth' and table_name='users' and column_name='email_confirmed_at';",
        ) ==
        '1') {
      break;
    }
    if (i >= 60) throw StateError('Auth schema not ready');
    await Future<void>.delayed(const Duration(seconds: 1));
  }
  await migrate();
  final grants = logins.entries
      .map((e) => 'grant ${e.value} to gc_${e.key} with inherit false;')
      .join('\n');
  final owner = host['CI_OWNER']!;
  final app = readEnv('webhook')['GITHUB_APP_ID']!;
  final domain = host['CI_GITHUB_HOST']!;
  final mac = host['CI_MACOS'] == 'true';
  if (!RegExp(r'^[a-z0-9.-]+(:[0-9]{1,5})?$').hasMatch(domain)) {
    throw FormatException('Invalid domain');
  }
  final policy = owner.isEmpty
      ? ''
      : "insert into private.ci_on_connect(host,app_id,owner_id,macos) values ('$domain',${int.parse(app)},${int.parse(owner)},$mac);";
  await sql('''
    begin;
    $grants
    ${File('runtime/bootstrap.sql').readAsStringSync()}
    $policy
    update private.build_dispatch set capacity=${mac ? 4 : 3}, macos_capacity=${mac ? 1 : 0};
    commit;
  ''', admin: true);
  stdout.writeln(
    'Database initialized. Dispatch remains paused until activation.',
  );
}

Future<void> drain() async {
  await sql('''
    begin;
    update private.build_dispatch set worker_url=null,wake_token=null,wake_until=null;
    update private.github_dispatch set worker_url=null,wake_token=null,wake_until=null;
    commit;
  ''');
  if (await sql(
        'select count(*) from private.build_requests where slot is not null;',
      ) !=
      '0') {
    throw StateError(
      'Waiting for active VMs. Dispatch paused. Run again after cleanup.',
    );
  }
}

Future<void> activate() async {
  await sql("""
    begin;
    update private.build_dispatch set worker_url='http://build-runtime:9000/build-worker';
    update private.github_dispatch set worker_url='http://build-runtime:9000/github-builds';
    commit;
  """);
}

Future<void> check({bool active = true}) async {
  final state = await sql("""
   select
     (select count(*) from private.build_requests where slot is not null and heartbeat_at<now()-interval '3 minutes'),
     (select count(*) from private.github_events where due is not null and attempts>=8),
     (select count(*) from private.github_builds where due is not null and attempts>=8),
     (select count(*) from public.build_jobs where status='queued' and created_at<now()-interval '30 minutes'),
     (select count(*) from private.github_dispatch where worker_url is null),
     (select count(*) from private.build_dispatch where worker_url is null);
  """);
  final counts = state.split('|').map(int.parse).toList();
  stdout.writeln(
    'stale VMs, discovery failures, check failures, delayed jobs, paused GitHub, paused workers: $state',
  );
  if (counts.take(active ? 6 : 4).any((n) => n != 0)) {
    throw StateError('CI health check failed');
  }
}
