import 'dart:io';

Future<bool> runApkBuilder(
  String executable,
  List<String> args, {
  required String project,
  required Map<String, String>? environment,
}) async {
  final Process builder;
  try {
    builder = await Process.start(
      executable,
      args,
      workingDirectory: project,
      environment: environment,
      mode: ProcessStartMode.inheritStdio,
    );
  } on ProcessException {
    // Older images and self-hosted runners may lack the helper.
    return false;
  }

  // 78 declines the request before starting a build. Never retry a real
  // build failure, even when the underlying Flutter command returns 78.
  return switch (await builder.exitCode) {
    0 => true,
    78 => false,
    final status => throw StateError('Runner APK build failed (exit $status).'),
  };
}
