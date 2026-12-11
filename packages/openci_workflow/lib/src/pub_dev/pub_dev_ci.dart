import 'dart:io';

import '../dart/pub_dev_publisher.dart';
import '../dart/pub_publish_result.dart';

class PubDevCI {
  const PubDevCI({String Function(String? dir)? resolveDirectory})
    : _resolveDirectory = resolveDirectory;

  final String Function(String? dir)? _resolveDirectory;

  Future<PubPublishResult> publish({
    required String serviceAccountJsonBase64,
    bool skipIfPublished = false,
    String? dir,
  }) => PubDevPublisher().publish(
    workingDirectory:
        _resolveDirectory?.call(dir) ?? Directory(dir ?? '.').absolute.path,
    serviceAccountJsonBase64: serviceAccountJsonBase64,
    skipIfPublished: skipIfPublished,
  );
}
