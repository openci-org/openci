import 'dart:convert';
import 'dart:io';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:test/test.dart';

import '../../tool/host/settings.dart';
import '../../tool/host/snapshot.dart';
import '../../tool/host/transfer.dart';

void main() {
  late Directory sandbox;
  late Map<String, dynamic> setup;

  setUp(() {
    setup = jsonDecode(File('runtime/host.example.json').readAsStringSync());
    final github = setup['github'] as Map;
    github.updateAll((key, value) => value == '' ? 'fixture' : value);
    github['GITHUB_APP_ID'] = '123';
    github['GITHUB_APP_PRIVATE_KEY'] = 'sample\nkey';
    sandbox = Directory.systemTemp.createTempSync('genuineci-');
  });
  tearDown(() {
    sandbox.deleteSync(recursive: true);
  });

  Map<String, String> load(String name) =>
      readEnv(name, directory: sandbox.path);
  void write() =>
      configure('${sandbox.path}/setup.json', directory: sandbox.path);
  void generate() {
    privateFile('${sandbox.path}/setup.json', jsonEncode(setup));
    write();
  }

  test('bootstrap isolates service roles and disables signup by default', () {
    generate();
    final browser = load('kong');
    final api = load('dashboard-api');
    final storage = load('storage');
    final build = load('build');
    expect(load('host')['GOTRUE_DISABLE_SIGNUP'], 'true');
    expect(load('host')['CI_OWNER'], '');
    expect(browser['SUPABASE_PUBLISHABLE_KEY'], startsWith('sb_publishable_'));
    expect(
      browser['SUPABASE_PUBLISHABLE_KEY'] == api['SUPABASE_ANON_KEY'],
      isTrue,
    );
    expect(api.containsKey('GITHUB_APP_PRIVATE_KEY'), isFalse);
    expect(build.containsKey('SERVICE_KEY'), isFalse);
    expect(build['GITHUB_APP_PRIVATE_KEY'], r'sample\nkey');
    expect(load('webhook').containsKey('BUILD_WORKER_DB_URL'), isFalse);
    final passwords = load('passwords');
    expect(passwords.values.toSet(), hasLength(passwords.length));
    final service = JWT.verify(
      storage['SERVICE_KEY']!,
      SecretKey(storage['AUTH_JWT_SECRET']!),
    );
    expect(service.payload['role'], 'service_role');
    expect(
      () => JWT.verify(
        storage['SERVICE_KEY']!,
        SecretKey(load('auth')['GOTRUE_JWT_SECRET']!),
      ),
      throwsA(isA<JWTException>()),
    );
    for (final file in sandbox.listSync().whereType<File>()) {
      expect(file.statSync().mode & 0x3f, 0);
    }
    expect(() => write(), throwsStateError);
  });

  test('separate Web callback, enterprise host and explicit owner', () {
    setup['webOrigin'] = 'https://dashboard.example.org';
    setup['githubOwnerId'] = 444;
    setup['github']['GITHUB_API_BASE_URL'] =
        'https://git.example.org:8443/api/v3';
    generate();
    final host = load('host');
    expect(host['CI_GITHUB_HOST'], 'git.example.org:8443');
    expect(host['CI_OWNER'], '444');
    expect(host['DASHBOARD_ORIGIN'], setup['origin']);
    expect(host['DASHBOARD_WEB_ORIGIN'], setup['webOrigin']);
    expect(
      load('dashboard-api')['BILLING_DASHBOARD_ORIGIN'],
      setup['webOrigin'],
    );
    expect(
      Uri.parse(load('build')['BUILD_CACHE_URL']!).origin,
      setup['origin'],
    );
  });

  test(
    'invalid origin or injected env cannot write a partial installation',
    () {
      for (final url in [
        'http://example.org',
        'https://user:pass@example.org',
        'https://example.org/',
        'https://example.org?foo',
      ]) {
        expect(() => httpsOrigin(url), throwsFormatException);
      }
      setup['smtp']['GOTRUE_SMTP_USER'] = 'test\nOVERRIDE=1';
      expect(generate, throwsFormatException);
      expect(sandbox.listSync(), hasLength(1));
    },
  );

  test('restore protects existing settings before touching Docker', () async {
    privateFile(
      '${sandbox.path}/complete.json',
      jsonEncode({'image': postgresImage}),
    );
    privateFile('${sandbox.path}/.env.db', 'existing');
    File('${sandbox.path}/runtime/compose.yaml').createSync(recursive: true);
    final result = await Process.run(Platform.resolvedExecutable, [
      File('tool/host.dart').absolute.path,
      'restore',
      '.',
      'data',
      'keys',
      'test',
    ], workingDirectory: sandbox.path);
    expect(result.exitCode, isNot(0));
    expect(result.stderr, contains('separate, unconfigured checkout'));
    expect(File('${sandbox.path}/.env.db').readAsStringSync(), 'existing');
  });

  test('data and key snapshots require distinct recipients', () async {
    await expectLater(
      snapshot('${sandbox.path}/case1', 'same', 'same'),
      throwsArgumentError,
    );
    expect(Directory('${sandbox.path}/case1').existsSync(), isFalse);
  });

  test('activation requires the same GitHub App on all services', () {
    generate();
    final services = ['webhook', 'dashboard-api', 'build'].map(load).toList();
    final repos = [
      {'host': 'github.com', 'appId': 123},
    ];
    expect(matchesInstallation(repos, services), isTrue);
    services.first['GITHUB_APP_ID'] = '789';
    expect(matchesInstallation(repos, services), isFalse);
    services.first['GITHUB_APP_ID'] = '123';
    services.last['GITHUB_API_BASE_URL'] = 'https://github.example.test/api/v3';
    expect(matchesInstallation(repos, services), isFalse);
  });

  test(
    'a single migration repo stays reserved and both keys stay isolated',
    () {
      const scope = '456:9:42:ee176b07-27ad-49a8-86cb-ed9cae6e140a';
      const secret = 'GITHUB_MIGRATION_WEBHOOK_SECRET';
      const key = 'GITHUB_MIGRATION_APP_PRIVATE_KEY';
      const app = 'GITHUB_MIGRATION_APP';
      (setup['github'] as Map<String, dynamic>).addAll({
        app: scope,
        secret: 'second-hook',
        key: 'second\nkey',
      });
      generate();
      final services = ['webhook', 'dashboard-api', 'build'].map(load).toList();
      final [webhook, dashboard, worker] = services;
      expect(webhook[secret], 'second-hook');
      expect(worker[key], r'second\nkey');
      expect(
        dashboard.containsKey(secret) || dashboard.containsKey(key),
        isFalse,
      );
      expect(worker.containsKey(secret) || webhook.containsKey(key), isFalse);
      expect(checkGitHubServices(services), (
        repositoryId: 42,
        installationId: 9,
      ));
      bool eligible(int id, int installation) => matchesInstallation([
        {
          'host': 'github.com',
          'appId': 123,
          'repositoryId': id,
          'installationId': installation,
        },
      ], services);
      expect(eligible(42, 8), isFalse);
      expect(eligible(41, 9), isFalse);
      expect(eligible(41, 8), isTrue);
      dashboard.remove(app);
      expect(eligible(41, 8), isFalse);
      dashboard[app] = scope;
      webhook[secret] = webhook['GITHUB_WEBHOOK_SECRET']!;
      expect(eligible(41, 8), isFalse);
      webhook[secret] = 'second-hook';
      worker.remove(key);
      expect(eligible(41, 8), isFalse);
    },
  );

  test('incomplete migration config fails before writing credentials', () {
    setup['github']['GITHUB_MIGRATION_APP'] =
        '456:9:42:ee176b07-27ad-49a8-86cb-ed9cae6e140a';
    expect(generate, throwsFormatException);
    expect(sandbox.listSync(), hasLength(1));
  });
}
