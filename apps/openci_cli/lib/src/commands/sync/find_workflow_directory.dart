import 'dart:io';

import 'package:path/path.dart' as p;

const workflowDirectoryNames = ['genuineci', 'openci'];

Directory? findWorkflowDirectory(
  Directory? startDirectory, {
  bool requirePubspec = false,
}) {
  var directory = (startDirectory ?? Directory.current).absolute;
  while (true) {
    if (!requirePubspec ||
        File(p.join(directory.path, 'pubspec.yaml')).existsSync()) {
      for (final name in workflowDirectoryNames) {
        final path = p.join(directory.path, name);
        if (FileSystemEntity.typeSync(path, followLinks: false) ==
            FileSystemEntityType.directory) {
          return Directory(path);
        }
      }
    }
    final parent = directory.parent;
    if (parent.path == directory.path) return null;
    directory = parent;
  }
}
