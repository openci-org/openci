// Use the existing private database with no published PostgreSQL port.
import 'dart:convert';
import 'dart:io';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:http/http.dart' as http;
import 'package:postgres/postgres.dart';
import 'package:supabase/supabase.dart' show GoTrueAdminApi;

import '../migration/cutover.dart' as teams;
import '../migration/export.dart' show fromFirebase;
import '../migration/import.dart' as source;
import 'compose.dart' show compose, host;
import 'settings.dart';

// Imported teams must use the OAuth App. An existing delivery-only repo
// is reserved even if both Apps are installed on it.
bool matchesInstallation(
  List<dynamic> repositories,
  List<Map<String, String>> services,
) {
  try {
    if (services.length != 3) return false;
    final reserved = checkGitHubServices(services);
    final service = services.first;
    final api = Uri.parse(service['GITHUB_API_BASE_URL']!);
    final domain = api.authority == 'api.github.com'
        ? 'github.com'
        : api.authority;
    final app = int.parse(service['GITHUB_APP_ID']!);
    return repositories.every(
      (r) =>
          r['host'] == domain &&
          r['appId'] == app &&
          (reserved == null ||
              (r['repositoryId'] != reserved.repositoryId &&
                  r['installationId'] != reserved.installationId)),
    );
  } on FormatException {
    return false;
  }
}

Future<void> transfer(List<String> args) async {
  final importing = args.first == 'import';
  final apply = args.last == '--apply';
  final operation = args.take(args.length - (apply ? 1 : 0)).toList();
  if ((importing && operation.length != 1) ||
      (!importing &&
          (operation.length != 2 ||
              !teams.Cutover.values.any((e) => e.name == operation.last)))) {
    stderr.writeln(
      'Use import [--apply] or cutover activate|rollback [--apply]',
    );
    exitCode = 64;
    return;
  }
  final client = http.Client();
  Process? tunnel;
  Socket? socket;
  Connection? db;
  try {
    final data =
        jsonDecode(await stdin.transform(utf8.decoder).join()) as source.Json;
    if (!importing &&
        operation.last == 'activate' &&
        !matchesInstallation(data['repositories'] as List, gitHubServices())) {
      stderr.writeln(
        'Reviewed GitHub host or App differs from this installation.',
      );
      exitCode = 1;
      return;
    }
    // Only one local connection. Use the container's network address (SCRAM),
    // never its trusted 127.0.0.1 database interface.
    final listener = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    try {
      final stream = await Process.start('docker', [
        ...compose,
        'exec',
        '-T',
        'db',
        'nc',
        'db',
        '5432',
      ]);
      tunnel = stream;
      stream.stderr.drain<void>().ignore();
      final ready = listener.first.then((s) {
        socket = s;
        s.cast<List<int>>().pipe(stream.stdin).ignore();
        stream.stdout.pipe(s).ignore();
      });
      db = await Connection.open(
        Endpoint(
          host: '127.0.0.1',
          port: listener.port,
          database: 'postgres',
          username: 'supabase_admin',
          password: readEnv('passwords')['supabase_admin'],
        ),
        settings: const ConnectionSettings(
          sslMode: SslMode.disable,
          connectTimeout: Duration(seconds: 10),
        ),
      );
      await ready;
    } finally {
      await listener.close();
    }
    for (final setting in [
      "log_statement='none'",
      'log_parameter_max_length=0',
      'log_parameter_max_length_on_error=0',
      "log_min_error_statement='panic'",
    ]) {
      await db.execute('set $setting');
    }
    if (importing) {
      GoTrueAdminApi? admin;
      if (apply) {
        final idle = await db.execute('''
          select b.worker_url is null and g.worker_url is null and
            not exists (select from private.build_requests where slot is not null)
          from private.build_dispatch b cross join private.github_dispatch g
        ''');
        if (idle.single.first != true) {
          stderr.writeln('Pause dispatch and drain workers before import.');
          exitCode = 1;
          return;
        }
        final token = JWT({'role': 'service_role'}, issuer: 'supabase').sign(
          SecretKey(readEnv('auth')['GOTRUE_JWT_SECRET']!),
          expiresIn: const Duration(minutes: 10),
        );
        admin = GoTrueAdminApi(
          'http://127.0.0.1:${host['KONG_HTTP_PORT']}/auth/v1',
          headers: {
            'Authorization': 'Bearer $token',
            'apikey': readEnv('kong')['SUPABASE_PUBLISHABLE_KEY']!,
          },
          httpClient: client,
        );
      }
      final report = await source.migrate(
        data.containsKey('dataConnect') ? fromFirebase(data) : data,
        db,
        admin: admin,
        apply: apply,
      );
      stdout.writeln(jsonEncode(report.json(apply)));
      if (report.quarantine.isNotEmpty) exitCode = 2;
    } else {
      final action = teams.Cutover.values.byName(operation.last);
      await teams.cutover(db, data, action, apply: apply);
      stdout.writeln('${action.name} ${apply ? "applied" : "validated"}');
    }
  } on Object {
    stderr.writeln(
      'Migration stopped. Check local services, input, authorization and pending work. Previously committed teams can be resumed.',
    );
    exitCode = 1;
  } finally {
    client.close();
    await db?.close();
    socket?.destroy();
    tunnel?.kill();
  }
}
