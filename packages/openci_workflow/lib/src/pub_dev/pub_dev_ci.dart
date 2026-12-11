import 'dart:io';

import '../command_runner.dart';
import '../dart/pub_dev_publisher.dart';
import '../dart/pub_publish_result.dart';

class PubDevCI {
  const PubDevCI({
    String Function(String? dir)? resolveDirectory,
    Future<void> Function(String command, {required String workingDirectory})
        commandRunner =
        runCommand,
  }) : _resolveDirectory = resolveDirectory,
       _runCommand = commandRunner;

  final String Function(String? dir)? _resolveDirectory;
  final Future<void> Function(
    String command, {
    required String workingDirectory,
  })
  _runCommand;

  String _directory(String? dir) =>
      _resolveDirectory?.call(dir) ?? Directory(dir ?? '.').absolute.path;

  /// Validates the package for publication without uploading it.
  Future<void> dryRun({String? dir}) => _runCommand(
    'dart pub publish --dry-run',
    workingDirectory: _directory(dir),
  );

  Future<PubPublishResult> publish({
    required String serviceAccountJsonBase64,
    bool skipIfPublished = false,
    String? dir,
  }) => PubDevPublisher().publish(
    workingDirectory: _directory(dir),
    serviceAccountJsonBase64: serviceAccountJsonBase64,
    skipIfPublished: skipIfPublished,
  );
}
