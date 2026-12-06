import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import 'quote_shell_argument.dart';

/// Supplies a Gradle launcher option for this build and keeps JVM arguments
/// from project or user properties out of the build log and command line.
Future<T> withLinuxGradleHeap<T>(
  String directory,
  Future<T> Function(Map<String, String> environment) build,
) async {
  final env = Platform.environment;
  Map<String, String> environmentWith(String option) => {
    'GRADLE_OPTS': [option, ?env['GRADLE_OPTS']].join(' '),
  };
  final root = p.absolute(directory);
  final project = [
    p.join(root, 'android'),
    p.join(root, '.android'),
    root,
  ].firstWhere((path) => Directory(path).existsSync(), orElse: () => root);
  final home =
      env['GRADLE_USER_HOME'] ??
      (env['HOME'] == null ? null : p.join(env['HOME']!, '.gradle'));
  final paths = [
    if (env['GRADLE_HOME'] case final install?)
      p.join(project, install, 'gradle.properties'),
    p.join(project, 'gradle.properties'),
    if (home != null) p.join(project, home, 'gradle.properties'),
  ];
  if (!paths.any((path) => File(path).existsSync())) {
    return build(environmentWith('-Dorg.gradle.jvmargs=-Xmx3g'));
  }

  final source = await Isolate.resolvePackageUri(
    Uri.parse('package:openci_workflow/src/GradleHeap.java'),
  );
  if (source == null) {
    throw StateError(
      'Could not locate the Gradle heap helper in openci_workflow.',
    );
  }
  final temporary = await Directory.systemTemp.createTemp('openci-gradle-');
  try {
    final argsFile = p.join(temporary.path, 'launcher.args');
    final javaHome = env['JAVA_HOME'];
    final result = await Process.run(
      javaHome == null ? 'java' : p.join(javaHome, 'bin', 'java'),
      [source.toFilePath(), argsFile, ...paths],
      workingDirectory: directory,
    );
    if (result.exitCode != 0) {
      throw StateError('Could not prepare the Gradle daemon JVM arguments.');
    }
    return await build(environmentWith(quoteShellArgument('@$argsFile')));
  } finally {
    await temporary.delete(recursive: true);
  }
}
