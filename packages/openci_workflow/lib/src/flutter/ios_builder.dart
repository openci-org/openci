import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../cache/cache_client.dart';
import '../machine_type.dart';
import '../open_ci.dart';
import '../workflow_context.dart';
import 'flutter_version.dart';

/// A missing helper or exit 78 declines the request before it starts.
/// A failed archive or export must not be retried as an ordinary build.
Future<bool> tryIosBuilder(
  OpenCI ci, {
  required String? dir,
  required String? buildNumber,
  String? exportOptionsPlist,
  String? bundleId,
  String executable = '/opt/openci/bin/build-ipa',
  Map<String, String>? environment,
}) async {
  if (ci.machine != MachineType.macOsLatest ||
      ci.flutterVersion != FlutterVersion.v3_50_3 ||
      CacheClient.fromEnvironment(environment: environment) == null) {
    return false;
  }
  try {
    if (ci.context is! PullRequestContext) return false;
  } on StateError {
    return false;
  }

  final project = ci.resolveWorkingDirectory(dir ?? ci.currentWorkingDirectory);
  final request = jsonEncode({
    'workspace': p.absolute(ci.workspacePath),
    'flutterVersion': ci.flutterVersion!.value,
    'buildNumber': buildNumber,
    'exportOptionsPlist': exportOptionsPlist,
    'bundleId': bundleId,
  });
  final Process process;
  try {
    process = await Process.start(
      executable,
      ['release-v1', request],
      workingDirectory: project,
      environment: environment,
      mode: ProcessStartMode.inheritStdio,
    );
  } on ProcessException {
    return false;
  }
  return switch (await process.exitCode) {
    0 => true,
    78 => false,
    final code => throw StateError('Runner iOS build failed (exit $code).'),
  };
}
