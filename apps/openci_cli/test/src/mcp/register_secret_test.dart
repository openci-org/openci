import 'dart:async';
import 'dart:convert';

import 'package:dart_mcp/client.dart';
import 'package:dart_mcp/stdio.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openci_cli_plus/src/credential_store/credential_config.dart';
import 'package:openci_cli_plus/src/mcp/local_secret_prompt.dart';
import 'package:openci_cli_plus/src/mcp/open_ci_mcp_server.dart';
import 'package:test/test.dart';

import '../../helpers/secret_functions.dart';

void main() {
  const profile = AuthProfile(
    authType: 'supabase',
    supabasePublishableKey: 'sb_publishable_test',
    serverUrl: '$secretServer/',
    teamId: 'team<one>',
    token: 'test-auth-token',
  );
  const value = 'test-only 密 + / & = % 🔑';
  const name = 'API_TOKEN';
  late AuthProfile? active;
  late Completer<Uri> opened;
  late List<http.Request> requests;
  late StringBuffer wire;
  late http.Client browser;
  late ServerConnection connection;
  late MockClientHandler backend;

  setUp(() async {
    active = profile;
    opened = Completer<Uri>();
    requests = [];
    wire = StringBuffer();
    browser = http.Client();
    backend = (r) async => r.method == 'GET' ? secretList([]) : savedSecret();
    final api = MockClient((request) {
      requests.add(request);
      return backend(request);
    });
    final input = StreamController<List<int>>();
    final output = StreamController<List<int>>();
    Stream<List<int>> record(Stream<List<int>> stream) => stream.map((bytes) {
      wire.write(utf8.decode(bytes));
      return bytes;
    });
    final server = OpenCiMcpServer(
      stdioChannel(input: record(input.stream), output: output.sink),
      () async => active,
      api,
      secretPrompt: LocalSecretPrompt(
        openBrowser: (uri) async => opened.complete(uri),
      ),
    );
    final client = MCPClient(Implementation(name: 'test', version: '1'));
    connection = client.connectServer(
      stdioChannel(input: record(output.stream), output: input.sink),
    );
    await connection.initialize(
      InitializeRequest(
        protocolVersion: ProtocolVersion.latestSupported,
        capabilities: client.capabilities,
        clientInfo: client.implementation,
      ),
    );
    connection.notifyInitialized();
    addTearDown(() async {
      await connection.shutdown();
      await server.done;
      browser.close();
      api.close();
      for (final private in [value, profile.token]) {
        expect(wire.toString(), isNot(contains(private)));
      }
    });
  });

  Future<CallToolResult> register() => connection.callTool(
    CallToolRequest(name: 'register_secret', arguments: {'name': name}),
  );
  Future<http.Response> submit(Uri uri, Map<String, String> fields) =>
      browser.post(uri, headers: {'origin': uri.origin}, body: fields);
  String message(CallToolResult result) =>
      (result.content.single as TextContent).text;

  test(
    'saves the masked browser input once and returns only metadata over MCP',
    () async {
      final result = register();
      final uri = await opened.future;
      expect(uri.host, '127.0.0.1');
      final form = await browser.get(uri);
      expect(form.statusCode, 200);
      expect(form.headers['cache-control'], 'no-store');
      expect(form.body, contains('type="password"'));
      expect(form.body, contains(name));
      expect(form.body, contains('team&lt;one&gt;'));
      expect(requests, isEmpty);
      final receipt = await submit(uri, {'value': value});
      expect(receipt.statusCode, 200);
      expect(receipt.body, isNot(contains(value)));
      expect(jsonDecode(message(await result)), {
        'status': 'saved',
        'team_id': profile.teamId,
        'name': name,
      });
      expect(requests.map(secretAction), ['list', 'create']);
      final saved = requests.last;
      expect(saved.url.toString(), secretFunctionUrl);
      expect(saved.headers['authorization'], 'Bearer ${profile.token}');
      expect(secretData(saved), {
        'action': 'create',
        'team_id': profile.teamId,
        'name': name,
        'value': value,
      });
      expect(wire.toString(), isNot(contains(uri.path)));
      await expectLater(
        submit(uri, {'value': value}),
        throwsA(isA<http.ClientException>()),
      );
    },
  );

  test(
    'rejects invalid submissions and honours cancellation without saving',
    () async {
      final result = register();
      final uri = await opened.future;
      expect((await browser.get(uri.replace(path: '/'))).statusCode, 404);
      expect(
        (await browser.get(
          uri,
          headers: {'host': 'elsewhere.invalid'},
        )).statusCode,
        404,
      );
      for (final origin in ['https://elsewhere.invalid', 'null']) {
        expect(
          (await browser.post(
            uri,
            headers: {'origin': origin},
            body: {'value': value},
          )).statusCode,
          403,
        );
      }
      expect((await submit(uri, {'value': '   '})).statusCode, 400);
      expect((await submit(uri, {'value': 'a' * 65537})).statusCode, 400);
      expect((await submit(uri, {'cancel': '1'})).statusCode, 200);
      expect(jsonDecode(message(await result)), {'status': 'cancelled'});
      expect(requests, isEmpty);
    },
  );

  test('requires authentication before opening the form', () async {
    active = null;
    final result = await register();
    expect(result.isError, isTrue);
    expect(message(result), contains('openci login'));
    expect(opened.isCompleted, isFalse);
    expect(requests, isEmpty);
  });

  test('disconnecting the MCP client closes the form without saving', () async {
    final stopped = expectLater(register(), throwsA(isA<StateError>()));
    final uri = await opened.future;
    await connection.shutdown();
    await stopped;
    await expectLater(
      submit(uri, {'value': value}),
      throwsA(isA<http.ClientException>()),
    );
    expect(requests, isEmpty);
  });

  test('expires an unused form and closes its listener', () async {
    final prompt = LocalSecretPrompt(
      timeout: const Duration(milliseconds: 100),
      openBrowser: (uri) async => opened.complete(uri),
    );
    final expired = expectLater(
      prompt.read(name, profile.teamId),
      throwsA(
        isA<SecretPromptException>().having(
          (e) => e.message,
          'message',
          contains('expired'),
        ),
      ),
    );
    final uri = await opened.future;
    await expired;
    await expectLater(browser.get(uri), throwsA(isA<http.ClientException>()));
  });

  for (final changed in [
    profile.copyWith(teamId: 'another-team'),
    profile.copyWith(serverUrl: 'https://another.example.com'),
  ]) {
    test(
      'does not save when the confirmed destination changes to $changed',
      () async {
        final result = register();
        final uri = await opened.future;
        active = changed;
        await submit(uri, {'value': value});
        final response = await result;
        expect(response.isError, isTrue);
        expect(message(response), contains('changed'));
        expect(requests, isEmpty);
      },
    );
  }

  for (final status in [403, 500, 200]) {
    test(
      'reports a failed or unconfirmed save without echoing HTTP $status body',
      () async {
        backend = (_) async =>
            http.Response(jsonEncode({'error': value}), status);
        final result = register();
        await submit(await opened.future, {'value': value});
        expect((await result).isError, isTrue);
        expect(requests, hasLength(1));
      },
    );
  }

  test(
    'keeps the original prompt when a second registration is requested',
    () async {
      final first = register();
      final uri = await opened.future;
      final second = await register();
      expect(second.isError, isTrue);
      expect(message(second), contains('already open'));
      await submit(uri, {'cancel': '1'});
      await first;
      expect(requests, isEmpty);
    },
  );
}
