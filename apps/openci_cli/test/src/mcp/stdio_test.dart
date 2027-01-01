import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:dart_mcp/client.dart';
import 'package:dart_mcp/stdio.dart';
import 'package:test/test.dart';

void main() {
  test(
    'the CLI speaks MCP over pipes and validates input before authentication',
    () async {
      final library = await Isolate.resolvePackageUri(
        Uri.parse('package:openci_cli_plus/openci_cli_plus.dart'),
      );
      final main = library!.resolve('../bin/openci_cli_plus.dart').toFilePath();
      final process = await Process.start(Platform.resolvedExecutable, [
        main,
        'mcp',
      ]);
      addTearDown(() => process.kill());
      final errors = utf8.decoder.bind(process.stderr).join();
      final client = MCPClient(Implementation(name: 'test', version: '1'));
      final connection = client.connectServer(
        stdioChannel(input: process.stdout, output: process.stdin),
      );
      final init = await connection.initialize(
        InitializeRequest(
          protocolVersion: ProtocolVersion.latestSupported,
          capabilities: client.capabilities,
          clientInfo: client.implementation,
        ),
      );
      expect(init.serverInfo.name, 'openci');
      connection.notifyInitialized();
      final tools = await connection.listTools(ListToolsRequest());
      expect(
        tools.tools.map((t) => t.name),
        unorderedEquals([
          'find_jobs',
          'get_job_logs',
          'cancel_job',
          'retry_job',
          'register_secret',
          'sync_workspace',
        ]),
      );
      final workspace = await Directory.systemTemp.createTemp('openci-sync-');
      addTearDown(() => workspace.delete(recursive: true));
      await Directory('${workspace.path}/openci').create();
      await File(
        '${workspace.path}/pubspec.yaml',
      ).writeAsString('name: sample\n');
      final synced = await connection.callTool(
        CallToolRequest(
          name: 'sync_workspace',
          arguments: {'directory': workspace.path, 'mode': 'paths'},
        ),
      );
      expect(synced.isError, isFalse);
      expect(
        await File(
          '${workspace.path}/openci/generated/paths.g.dart',
        ).readAsString(),
        contains('WorkspacePaths'),
      );
      expect(
        await File(
          '${workspace.path}/openci/generated/secrets.g.dart',
        ).exists(),
        isFalse,
      );
      final invalidDirectory = await connection.callTool(
        CallToolRequest(
          name: 'sync_workspace',
          arguments: {'directory': '.', 'mode': 'paths'},
        ),
      );
      expect(invalidDirectory.isError, isTrue);
      final cancel = tools.tools.singleWhere((t) => t.name == 'cancel_job');
      expect(cancel.toolAnnotations!.readOnlyHint, isFalse);
      expect(cancel.toolAnnotations!.destructiveHint, isTrue);
      expect(cancel.toolAnnotations!.idempotentHint, isTrue);
      for (final args in [
        {'job_id': 'job'},
        {'job_id': '', 'expected_retry_count': 0},
        {'job_id': 'job', 'expected_retry_count': -1},
        {'job_id': 'job', 'expected_retry_count': 1.5},
        {'job_id': 'job', 'expected_retry_count': 2147483648},
        {'job_id': 'job', 'expected_retry_count': 0, 'team_id': 'other'},
      ]) {
        final invalid = await connection.callTool(
          CallToolRequest(name: 'cancel_job', arguments: args),
        );
        expect(invalid.isError, isTrue);
      }
      final register = tools.tools.singleWhere(
        (t) => t.name == 'register_secret',
      );
      expect(register.inputSchema.properties!.keys, ['name']);
      expect(register.toolAnnotations!.readOnlyHint, isFalse);
      expect(register.toolAnnotations!.destructiveHint, isTrue);
      for (final args in [
        {'name': 'API_TOKEN', 'value': 'invalid-private-input'},
        {
          'name': ['invalid-private-input'],
        },
        {'name': 'invalid-private-input'},
        <String, Object?>{},
      ]) {
        final invalid = await connection.callTool(
          CallToolRequest(name: 'register_secret', arguments: args),
        );
        expect(invalid.isError, isTrue);
        final message = (invalid.content.single as TextContent).text;
        expect(message, contains('Pass only'));
        expect(message, isNot(contains('invalid-private-input')));
      }
      final badSearch = await connection.callTool(
        CallToolRequest(name: 'find_jobs', arguments: {'commit_sha': 'short'}),
      );
      expect(badSearch.isError, isTrue);
      final invalid = await connection.callTool(
        CallToolRequest(name: 'get_job_logs', arguments: {}),
      );
      expect(invalid.isError, isTrue);
      await connection.shutdown();
      expect(await process.exitCode, 0);
      expect(await errors, isEmpty);
    },
  );
}
