import 'dart:io';

import 'package:path/path.dart' as p;

import 'cache_client.dart';
import 'cache_restore.dart';
import 'cache_save.dart';

/// Best-effort single-file cache scoped to a pull request.
///
/// Both operations return false when the runner has no cache session. Paths
/// are absolute or relative to the workflow's current working directory.
/// Keys are 1–256 ASCII letters, digits, underscores, periods, colons or
/// hyphens and must start with a letter or digit. The Android runner reserves
/// `release-apk-v1-` and `apksim-android-x64-debug-v1-` for base APKs
/// shared across pull requests. The macOS runner reserves `ios-archive-v1-`
/// for iOS archives. Firebase also supports Android debug bases on pushes to
/// the repository's default branch. Supabase grants access only on PRs.
final class CacheCI {
  CacheCI(this._directory);

  final String _directory;
  final CacheClient? _client = CacheClient.fromEnvironment();

  /// Returns true after replacing [path] with a verified copy of [key].
  ///
  /// On a miss or failed transfer, rebuild the file as usual.
  Future<bool> restore({required String key, required String path}) async {
    final client = _client;
    if (client == null || path.isEmpty) return false;
    return restoreCacheFile(
      client: client,
      key: key,
      destination: File(p.join(_directory, path)),
    );
  }

  /// Returns true if this call created [key] from the regular file at [path].
  ///
  /// Existing entries are never overwritten. A duplicate key, skipped save or
  /// upload failure returns false. Files must be 1 byte to 256 MiB inclusive.
  Future<bool> save({required String key, required String path}) async {
    final client = _client;
    if (client == null || path.isEmpty) return false;
    return saveCacheFile(
      client: client,
      key: key,
      source: File(p.join(_directory, path)),
    );
  }
}
