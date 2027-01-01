import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:openci_dart_functions/src/github_workflows.dart';
import 'package:openci_dart_functions/src/open_ci_parser.dart';
import 'package:openci_dart_functions/src/plan_jobs.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf;

// Internal only. The Edge Function supplies authenticated, revision-pinned
// source. The parser receives no tokens and never imports or runs that source.
Future<void> main() async {
  var active = 0;
  await shelf.serve(
    (request) async {
      if (active >= 4) return Response(503);
      active++;
      try {
        return await plan(request);
      } finally {
        active--;
      }
    },
    InternetAddress.anyIPv4,
    8080,
  );
}

Future<Response> plan(Request request) async {
  if (request.url.path != 'plan') return Response(404);
  if (request.method != 'POST') {
    return Response(405, headers: {'allow': 'POST'});
  }
  const limit = Duration(seconds: 10);
  final bytes = BytesBuilder(copy: false);
  try {
    await for (final chunk in request.read().timeout(limit)) {
      if (bytes.length + chunk.length > 4 * 1024 * 1024) return Response(413);
      bytes.add(chunk);
    }
  } on TimeoutException {
    return Response(408);
  }

  // Stop expensive AST/Glob work on untrusted input even if it is synchronous.
  final port = ReceivePort();
  final worker = await Isolate.spawn(
    _parse,
    (bytes.takeBytes(), port.sendPort),
    onExit: port.sendPort,
    onError: port.sendPort,
  );
  try {
    final result = await port.first.timeout(limit);
    if (result is! String) return Response(400);
    return Response.ok(result, headers: {'content-type': 'application/json'});
  } on TimeoutException {
    return Response(400);
  } finally {
    worker.kill(priority: Isolate.immediate);
    port.close();
  }
}

void _parse((Uint8List, SendPort) input) {
  final (bytes, reply) = input;
  final Object? data = jsonDecode(utf8.decode(bytes));
  if (data case {
    'event': final String event,
    'branch': final String branch,
    'workflows': final List<Object?> files,
    'changedFiles': final List<Object?>? changedFiles,
  }) {
    final fork = data.containsKey('fork') ? data['fork'] : false;
    if (!const {'push', 'pull_request', 'release'}.contains(event) ||
        fork is! bool ||
        (fork && event != 'pull_request') ||
        (event == 'release' && changedFiles != null) ||
        branch.trim().isEmpty ||
        branch.length > 1024 ||
        files.length > 128 ||
        (changedFiles != null &&
            (changedFiles.length > 3000 ||
                changedFiles.any((p) => p is! String || p.isEmpty)))) {
      return;
    }
    final paths = <String>{};
    final workflows = <Map<String, Object?>>[];
    // The Edge Function selects one directory per revision. Never combine
    // sources from both roots, even if their relative paths differ.
    String? root;
    for (final file in files) {
      if (file case {
        'path': final String path,
        'source': final String source,
      }) {
        root ??= path.startsWith('genuineci/') ? 'genuineci/' : 'openci/';
        if (path.length > 1024 ||
            !path.startsWith(root) ||
            !isWorkflowSourcePath(path.substring(root.length)) ||
            !paths.add(path) ||
            utf8.encode(source).length > 256 * 1024) {
          return;
        }
        final workflow = parseOpenCIWorkflow(source, path);
        if (workflow == null) continue;
        final match = matchWorkflow(
          workflow,
          eventType: fork ? 'fork_pull_request' : event,
          branch: branch,
          changedFiles: changedFiles?.cast<String>(),
        );
        if (match == TriggerMatch.none) continue;
        final name = workflow.workflowName;
        if (name.trim().isEmpty ||
            name.length > 255 ||
            RegExp(r'[\x00-\x1f\x7f]').hasMatch(name)) {
          return;
        }
        workflows.add({
          'path': path,
          'name': name,
          'flutterVersion': workflow.flutterVersion,
          'machine': workflow.machine.runsOn,
          'cancelPreviousRuns': workflow.cancelPreviousRuns,
          'skipped': match == TriggerMatch.skipped,
        });
      } else {
        return;
      }
    }
    reply.send(jsonEncode({'workflows': workflows}));
  }
}
