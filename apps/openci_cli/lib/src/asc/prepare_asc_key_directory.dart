import 'dart:io';

import 'package:cli_util/cli_util.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

/// Reserves an owner-only directory that survives cache and temporary cleanup.
Future<Directory> prepareAscKeyDirectory({
  @visibleForTesting Directory? dataDirectory,
}) async {
  final data = dataDirectory ?? Directory(BaseDirectories('openci').dataHome);
  final parent = Directory(p.join(data.absolute.path, 'asc-api-keys'));
  await parent.create(recursive: true);
  if (Platform.isWindows) return parent.createTemp('key-');

  // mktemp reserves the directory with owner-only permissions at creation.
  final template = p.join(parent.path, 'key-XXXXXXXXXX');
  final result = await Process.run('mktemp', ['-d', template]);
  if (result.exitCode != 0) {
    throw FileSystemException('mktemp failed: ${result.stderr}', template);
  }
  return Directory((result.stdout as String).trimRight());
}
