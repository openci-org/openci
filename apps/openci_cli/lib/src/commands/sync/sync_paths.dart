import 'dart:io';

import 'package:cli_util/cli_logging.dart';
import 'package:path/path.dart' as p;

import '../../extensions/file_extensions.dart';
import '../../i18n/i18n.dart';
import 'find_workflow_directory.dart';
import 'generate_bundle_ids.dart';
import 'generate_workspace_paths.dart';
import 'read_workspace_directories.dart';
import 'read_workspace_packages.dart';

class SyncPaths {
  final Logger _logger;
  final Directory? _workingDirectory;

  SyncPaths({required Logger logger, Directory? workingDirectory})
    : _logger = logger,
      _workingDirectory = workingDirectory;

  Future<int> run() async {
    try {
      final workflows = findWorkflowDirectory(
        _workingDirectory,
        requirePubspec: true,
      );
      if (workflows == null) {
        _logger.stderr(t.sync.paths.projectRootNotFound);
        return 1;
      }
      final root = workflows.parent;
      final packages = await readWorkspacePackages(root);
      final paths = await readWorkspaceDirectories(root, packages.values);
      final ids = await readIosBundleIds(root, packages.values);
      final source = generateWorkspacePaths(paths);
      final file = File(p.join(workflows.path, 'generated', 'paths.g.dart'));
      await file.writeAsStringAtomic(source);
      _logger.stdout(t.sync.paths.saved(path: file.path));
      final bundleFile = File(p.join(file.parent.path, 'bundle_ids.g.dart'));
      if (ids.isNotEmpty || await bundleFile.exists()) {
        await bundleFile.writeAsStringAtomic(generateBundleIds(ids));
        _logger.stdout(t.sync.paths.saved(path: bundleFile.path));
      }
      return 0;
    } on FormatException catch (error) {
      _logger.stderr(t.common.error(error: error.message));
    } on FileSystemException catch (error) {
      _logger.stderr(t.sync.paths.fileAccessFailed(path: error.path ?? ''));
    }
    return 1;
  }
}
