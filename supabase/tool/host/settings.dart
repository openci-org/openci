import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';

const postgresImage = 'public.ecr.aws/supabase/postgres:17.12.0.012';
final _random = Random.secure();
String randomKey([int bytes = 32]) => List.generate(
  bytes,
  (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
).join();

String storageToken(String key, String role) => JWT(
  {'role': role},
  issuer: 'supabase',
).sign(SecretKey(key), expiresIn: const Duration(days: 3650));

const files = [
  'db',
  'auth',
  'rest',
  'realtime',
  'kong',
  'dashboard-api',
  'webhook',
  'build',
  'storage',
];

const logins = {
  'connector': 'genuineci_github_connector',
  'writer': 'genuineci_secret_writer',
  'worker': 'genuineci_build_worker',
  'cache': 'genuineci_cache_reader',
  'artifacts': 'genuineci_artifact_api',
  'billing': 'genuineci_billing',
};

String envValue(String value) {
  if (value.contains(RegExp(r"[\x00\r\n']"))) {
    throw FormatException('Unsupported character in environment value');
  }
  return "'$value'";
}

void privateFile(String path, String content) {
  final file = File(path)..createSync(exclusive: true);
  if (Process.runSync('chmod', ['600', path]).exitCode != 0) {
    throw StateError('Cannot secure $path');
  }
  file.writeAsStringSync(content, flush: true);
}

Map<String, String> readEnv(String name, {String directory = "."}) =>
    Map.fromEntries(
      File(
        '$directory/.env.$name',
      ).readAsLinesSync().where((line) => line.isNotEmpty).map((
        line,
      ) {
        final i = line.indexOf('=');
        if (i <= 0 ||
            i + 3 > line.length ||
            line[i + 1] != "'" ||
            !line.endsWith("'")) {
          throw FormatException('Use quoted single-line values in .env.$name');
        }
        return MapEntry(
          line.substring(0, i),
          line.substring(i + 2, line.length - 1),
        );
      }),
    );

String httpsOrigin(String value) {
  final origin = Uri.parse(value);
  if (origin.scheme != 'https' ||
      origin.userInfo.isNotEmpty ||
      origin.host.isEmpty ||
      value != origin.origin) {
    throw const FormatException('Expected a plain HTTPS origin');
  }
  return value;
}

// One delivery-only App can remain pinned to its original team and repo.
// Validate both scopes before deploying any service or pausing workers.
typedef MigrationRepository = ({int repositoryId, int installationId});

MigrationRepository? migrationRepository(Map<String, String> github) {
  final scope = github['GITHUB_MIGRATION_APP'];
  const credentials = ['WEBHOOK_SECRET', 'APP_PRIVATE_KEY'];
  if (scope == null &&
      !credentials.any((k) => github.containsKey('GITHUB_MIGRATION_$k'))) {
    return null;
  }
  final fields = scope?.split(':') ?? [];
  if (fields.length != 4 ||
      !fields
          .take(3)
          .every(
            (v) =>
                RegExp(r'^[1-9][0-9]{0,15}$').hasMatch(v) &&
                int.parse(v) <= 9007199254740991,
          ) ||
      !RegExp(
        r'^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$',
      ).hasMatch(fields.last) ||
      fields.first == github['GITHUB_APP_ID'] ||
      credentials.any((k) {
        final value = github['GITHUB_MIGRATION_$k'];
        return value == null || value.isEmpty || value == github['GITHUB_$k'];
      })) {
    throw const FormatException(
      'Invalid GitHub migration scope or credentials',
    );
  }
  return (
    repositoryId: int.parse(fields[2]),
    installationId: int.parse(fields[1]),
  );
}

MigrationRepository? checkGitHubServices(List<Map<String, String>> services) {
  for (final key in [
    'GITHUB_API_BASE_URL',
    'GITHUB_APP_ID',
    'GITHUB_MIGRATION_APP',
  ]) {
    if (services.map((s) => s[key]).toSet().length != 1) {
      throw const FormatException(
        'GitHub services disagree on App configuration',
      );
    }
  }
  final [webhook, dashboard, worker] = services;
  const hookKey = 'GITHUB_MIGRATION_WEBHOOK_SECRET';
  const signingKey = 'GITHUB_MIGRATION_APP_PRIVATE_KEY';
  if (webhook.containsKey(signingKey) ||
      worker.containsKey(hookKey) ||
      dashboard.containsKey(hookKey) ||
      dashboard.containsKey(signingKey)) {
    throw const FormatException('Unexpected GitHub migration credentials');
  }
  return migrationRepository({...webhook, ...worker});
}

List<Map<String, String>> gitHubServices() =>
    ['webhook', 'dashboard-api', 'build'].map((name) => readEnv(name)).toList();

void configure(String path, {String directory = "."}) {
  final file = File(path);
  if (file.statSync().mode & 0x3f != 0) {
    throw StateError('Use chmod 600 on your configuration');
  }
  final data = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
  final project = data['project'] as String;
  final origin = httpsOrigin(data['origin'] as String);
  final web = httpsOrigin(data['webOrigin'] as String? ?? origin);
  if (!RegExp(r'^[a-z][a-z0-9-]{1,40}$').hasMatch(project) ||
      data['port'] == data['webhookPort'] ||
      ![
        data['port'],
        data['webhookPort'],
      ].every((v) => v is int && v > 0 && v < 65536) ||
      ![
        data['webRoot'],
        data['incusCA'],
      ].every((v) => v is String && v.startsWith('/') && !v.contains(':'))) {
    throw const FormatException('Invalid project, bind path or port');
  }
  final github = (data['github'] as Map).cast<String, String>();
  final smtp = (data['smtp'] as Map).cast<String, String>();
  final build = (data['build'] as Map).cast<String, String>();
  final owner = data['githubOwnerId'] as int?;
  if ((owner != null && owner <= 0) ||
      !RegExp(r'^[1-9][0-9]*$').hasMatch(github['GITHUB_APP_ID'] ?? '') ||
      !github.keys.every((k) => RegExp(r'^GITHUB_[A-Z_]+$').hasMatch(k)) ||
      !smtp.keys.every((k) => RegExp(r'^GOTRUE_SMTP_[A-Z_]+$').hasMatch(k)) ||
      !build.keys.every(
        (k) => RegExp(
          r'^(INCUS|ORCHARD|LIGHTNING|GENUINECI)_[A-Z_0-9]+$',
        ).hasMatch(k),
      )) {
    throw const FormatException('Invalid GitHub, SMTP or build configuration');
  }
  for (final key in [
    'GITHUB_APP_PRIVATE_KEY',
    'GITHUB_APP_SLUG',
    'GITHUB_APP_CLIENT_ID',
    'GITHUB_APP_CLIENT_SECRET',
    'GITHUB_WEBHOOK_SECRET',
  ]) {
    if ((github[key] ?? '').isEmpty) throw FormatException('Missing $key');
  }
  final originApi = Uri.parse(
    github['GITHUB_API_BASE_URL'] ?? 'https://api.github.com',
  );
  if (originApi.scheme != 'https' ||
      originApi.userInfo.isNotEmpty ||
      originApi.hasQuery ||
      originApi.hasFragment ||
      !RegExp(r'^[a-z0-9.-]+$').hasMatch(originApi.host)) {
    throw const FormatException('Invalid GitHub API host');
  }
  final jwt = randomKey(),
      storage = randomKey(),
      publishable = 'sb_publishable_${randomKey(24)}';
  final service = storageToken(storage, 'service_role');
  final passwords = {
    for (final role in [
      'postgres',
      'supabase_admin',
      'supabase_auth_admin',
      'authenticator',
      'supabase_storage_admin',
      'gc_webhook',
      'gc_scheduler',
      for (final id in logins.keys) 'gc_$id',
    ])
      role: randomKey(),
  };
  String db(String name) =>
      'postgresql://$name:${passwords[name]!}@db:5432/postgres';
  final migrating = migrationRepository(github) != null;
  final app = {
    'GITHUB_APP_ID': github['GITHUB_APP_ID']!,
    'GITHUB_API_BASE_URL': originApi.toString(),
    if (migrating) 'GITHUB_MIGRATION_APP': github['GITHUB_MIGRATION_APP']!,
  };
  final both = data['macos'] == true;
  final config = <String, Map<String, String>>{
    'host': {
      'COMPOSE_PROJECT_NAME': project,
      'SUPABASE_NETWORK': '${project}_private',
      'POSTGRES_DATA_VOLUME': '${project}_postgres_data',
      'POSTGRES_CONFIG_VOLUME': '${project}_postgres_config',
      'DASHBOARD_ORIGIN': origin,
      'DASHBOARD_WEB_ORIGIN': web,
      'DASHBOARD_WEB_ROOT': data['webRoot'] as String,
      'INCUS_CA_FILE': data['incusCA'] as String,
      'KONG_HTTP_PORT': (data['port'] as int).toString(),
      'WEBHOOK_BIND': '127.0.0.1',
      'GOTRUE_DISABLE_SIGNUP': (data['signup'] != true).toString(),
      'BUILD_WORKERS': both ? '6' : '5',
      'CI_OWNER': owner?.toString() ?? '',
      'CI_GITHUB_HOST': originApi.authority == 'api.github.com'
          ? 'github.com'
          : originApi.authority,
      'CI_MACOS': both.toString(),
      'CI_WEBHOOK_PORT': (data['webhookPort'] as int).toString(),
    },
    'passwords': passwords,
    'db': {
      'POSTGRES_PASSWORD': passwords['postgres']!,
      'JWT_SECRET': jwt,
      'JWT_EXP': '3600',
      'POSTGRES_DB': 'postgres',
    },
    'auth': {
      'GOTRUE_DB_DATABASE_URL': db('supabase_auth_admin'),
      'GOTRUE_JWT_SECRET': jwt,
      ...smtp,
    },
    'rest': {'PGRST_DB_URI': db('authenticator'), 'PGRST_JWT_SECRET': jwt},
    'realtime': {
      'DB_PASSWORD': passwords['supabase_admin']!,
      'API_JWT_SECRET': jwt,
      'METRICS_JWT_SECRET': randomKey(),
      'SECRET_KEY_BASE': randomKey(48),
      'DB_ENC_KEY': randomKey(8),
    },
    'kong': {
      'SUPABASE_PUBLISHABLE_KEY': publishable,
      'ANON_KEY': storageToken(jwt, 'anon'),
    },
    'dashboard-api': {
      ...app,
      for (final key in [
        'GITHUB_APP_SLUG',
        'GITHUB_APP_CLIENT_ID',
        'GITHUB_APP_CLIENT_SECRET',
      ])
        key: github[key]!,
      'SUPABASE_URL': 'http://kong:8000',
      'SUPABASE_ANON_KEY': publishable,
      'SUPABASE_DB_URL': db('gc_connector'),
      'TEAM_SECRETS_DB_URL': db('gc_writer'),
      'BUILD_CACHE_DB_URL': db('gc_cache'),
      'BUILD_CACHE_SERVICE_KEY': service,
      'BUILD_ARTIFACT_DB_URL': db('gc_artifacts'),
      'BUILD_ARTIFACT_SERVICE_KEY': service,
      'BILLING_DB_URL': db('gc_billing'),
      'BILLING_DASHBOARD_ORIGIN': web,
    },
    'webhook': {
      ...app,
      'GITHUB_WEBHOOK_SECRET': github['GITHUB_WEBHOOK_SECRET']!,
      if (migrating)
        'GITHUB_MIGRATION_WEBHOOK_SECRET':
            github['GITHUB_MIGRATION_WEBHOOK_SECRET']!,
      'SUPABASE_DB_URL': db('gc_webhook'),
    },
    'build': {
      ...app,
      ...build,
      'GITHUB_APP_PRIVATE_KEY': github['GITHUB_APP_PRIVATE_KEY']!.replaceAll(
        '\n',
        r'\n',
      ),
      if (migrating)
        'GITHUB_MIGRATION_APP_PRIVATE_KEY':
            github['GITHUB_MIGRATION_APP_PRIVATE_KEY']!.replaceAll('\n', r'\n'),
      'BUILD_WORKER_DB_URL': db('gc_worker'),
      'SUPABASE_DB_URL': db('gc_scheduler'),
      'BUILD_CACHE_URL': '$origin/functions/v1/build-cache',
      'BUILD_ARTIFACT_URL': '$origin/functions/v1/build-artifacts',
    },
    'storage': {
      'DATABASE_URL': db('supabase_storage_admin'),
      'AUTH_JWT_SECRET': storage,
      'ANON_KEY': storageToken(storage, 'anon'),
      'SERVICE_KEY': service,
    },
  };
  final output = {
    for (final entry in config.entries)
      '$directory/.env.${entry.key}': entry.value.entries
          .map((pair) => '${pair.key}=${envValue(pair.value)}\n')
          .join(),
  };
  if (output.keys.any((p) => File(p).existsSync())) {
    throw StateError('Existing installation. No files written.');
  }
  output.forEach(privateFile);
}
