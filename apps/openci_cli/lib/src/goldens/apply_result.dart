import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'workspace.dart';

const maxGoldenResultBytes = 64 * 1024 * 1024;
const _signature = [137, 80, 78, 71, 13, 10, 26, 10];

Future<List<String>> applyGoldenResult(
  Directory package,
  Map<String, String> original,
  List<int> result,
) async {
  if (result.length > maxGoldenResultBytes) {
    throw const FormatException('Golden result too large.');
  }
  final json = jsonDecode(utf8.decode(result));
  if (json is! Map || json['version'] != 1 || json['files'] is! List) {
    throw const FormatException('Invalid golden result.');
  }
  final entries = json['files'] as List;
  if (entries.length > 2048) {
    throw const FormatException('Too many golden files.');
  }
  final staging = await package.createTemp('.openci-goldens-');
  final pending = <({String path, File file, File staged, File backup})>[];
  final written = <({File file, File? backup})>[];
  final seen = <String>{};
  var keepBackups = false;
  Future<void> check(String path, File file) async {
    final digest = await file.exists()
        ? sha256.convert(await file.readAsBytes()).toString()
        : null;
    if (digest != original[path]) {
      throw FormatException('Local golden changed during the run: $path');
    }
  }

  try {
    for (final entry in entries) {
      if (entry case {
        'path': final String path,
        'sha256': final String digest,
        'data': final String encoded,
      }) {
        if (!isBaseline(path) || !seen.add(path.toLowerCase())) {
          throw FormatException('Unexpected golden path: $path');
        }
        final bytes = base64Decode(encoded);
        if (bytes.length < 33 ||
            !_signature.indexed.every((pair) => bytes[pair.$1] == pair.$2) ||
            ByteData.sublistView(bytes).getUint32(12) != 0x49484452 ||
            sha256.convert(bytes).toString() != digest) {
          throw FormatException('Invalid golden PNG: $path');
        }
        final file = await checkedFile(package, path);
        await check(path, file);
        if (original[path] == digest) continue;
        final staged = File(p.join(staging.path, 'new-${pending.length}'));
        await staged.writeAsBytes(bytes, flush: true);
        pending.add((
          path: path,
          file: file,
          staged: staged,
          backup: File(p.join(staging.path, 'old-${pending.length}')),
        ));
      } else {
        throw const FormatException('Invalid golden manifest entry.');
      }
    }
    for (final entry in pending) {
      final file = await checkedFile(package, entry.path);
      await check(entry.path, file);
      await file.parent.create(recursive: true);
      final backup = await file.exists()
          ? await file.rename(entry.backup.path)
          : null;
      try {
        await file.create(exclusive: true);
      } catch (_) {
        if (backup != null) {
          if (await file.exists()) {
            keepBackups = true;
            throw FileSystemException(
              'Concurrent edit. Original PNG saved in ${staging.path}',
              file.path,
            );
          }
          await backup.rename(file.path);
        }
        rethrow;
      }
      written.add((file: file, backup: backup));
      await entry.staged.rename(file.path);
    }
    return pending.map((entry) => entry.path).toList();
  } catch (_) {
    for (final entry in written.reversed) {
      try {
        if (entry.backup != null) {
          await entry.backup!.rename(entry.file.path);
        } else {
          await entry.file.delete();
        }
      } on FileSystemException {
        keepBackups = true;
      }
    }
    rethrow;
  } finally {
    if (!keepBackups) await staging.delete(recursive: true);
  }
}
