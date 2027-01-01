// Cold, consistent snapshots of one dedicated installation. Keep the
// identity for the configuration archive separate from the database.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'compose.dart';
import 'settings.dart';

final _settings = [
  '.env.host',
  '.env.passwords',
  for (final name in files) '.env.$name',
];

Future<void> _pipe(List<String> producer, List<String> consumer) async {
  final source = await Process.start(producer.first, producer.skip(1).toList());
  final output = source.stderr.drain<void>();
  try {
    final target = await Process.start(
      consumer.first,
      consumer.skip(1).toList(),
    );
    final stderr = target.stderr.drain<void>();
    final stdout = target.stdout.drain<void>();
    await source.stdout.pipe(target.stdin);
    await Future.wait([output, stderr, stdout]);
    if (await source.exitCode != 0 || await target.exitCode != 0) {
      throw StateError(
        'Archive failed. Do not use partial backups or volumes.',
      );
    }
  } finally {
    source.kill();
  }
}

List<String> _tar({
  required bool keys,
  required bool restore,
  Directory? staging,
  List<String>? names,
}) {
  final mode = restore ? '' : ',readonly';
  return [
    'docker',
    'run',
    '--rm',
    '--network',
    'none',
    '-i',
    for (final i in (keys ? [1] : [0, 2])) ...[
      '--mount',
      'type=volume,src=${(names ?? volumes)[i]},dst=/snapshot/v$i$mode',
    ],
    if (keys) ...[
      '--mount',
      'type=bind,src=${(staging ?? Directory.current).absolute.path},dst=/snapshot/env$mode',
    ],
    '--entrypoint',
    'tar',
    postgresImage,
    '-C',
    '/snapshot',
    restore ? '-xpf' : '-cpf',
    '-',
    if (keys) ...[
      'v1',
      for (final f in _settings) 'env/$f',
    ] else ...[
      'v0',
      'v2',
    ],
  ];
}

Future<void> snapshot(
  String directory,
  String recipient,
  String keyRecipient,
) async {
  if (recipient == keyRecipient ||
      ![
        recipient,
        keyRecipient,
      ].every((r) => RegExp(r'^age1[0-9a-z]{58}$').hasMatch(r))) {
    throw ArgumentError('Supply two distinct age recipients');
  }
  await run('age', ['--version']);
  final dest = Directory(directory).absolute;
  if (dest.path.startsWith('${Directory.current.absolute.path}/')) {
    throw StateError('Store backups outside the checkout');
  }
  if (dest.existsSync()) throw StateError('Use a new snapshot directory');
  for (final volume in volumes) {
    await run('docker', ['volume', 'inspect', volume]);
  }
  for (final path in _settings) {
    if (FileSystemEntity.typeSync(path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw StateError('Missing $path');
    }
  }
  final active = await sql('''
    select b.worker_url is not null,g.worker_url is not null
      from private.build_dispatch b cross join private.github_dispatch g;
  ''');
  if (active != 't|t' && active != 'f|f') {
    throw StateError('Inconsistent dispatch settings');
  }
  final services = (await dc([
    'ps',
    '--services',
    '--status',
    'running',
  ])).split('\n');
  try {
    await drain();
  } catch (_) {
    if (active == 't|t') await activate();
    rethrow;
  }
  try {
    if (services.contains('planner')) {
      await dc(['stop', '--timeout', '5', 'planner']);
    }
    await dc(['stop', '--timeout', '90']);
    if ((await dc(['ps', '--services', '--status', 'running'])).isNotEmpty) {
      throw StateError('Stop stack first');
    }
    dest.createSync(recursive: true);
    await run('chmod', ['700', dest.path]);
    final checksums = <String, String>{};
    for (final keys in [false, true]) {
      final name = keys ? 'keys' : 'data';
      final archive = File('${dest.path}/$name.tar.age');
      await _pipe(_tar(keys: keys, restore: false), [
        'age',
        '-r',
        keys ? keyRecipient : recipient,
        '-o',
        '${archive.path}.partial',
      ]);
      await run('chmod', ['600', '${archive.path}.partial']);
      await File('${archive.path}.partial').rename(archive.path);
      checksums[name] = (await sha256.bind(archive.openRead()).single)
          .toString();
    }
    privateFile(
      '${dest.path}/complete.json',
      jsonEncode({
        'image': postgresImage,
        'project': project,
        'created': DateTime.now().toUtc().toIso8601String(),
        'sha256': checksums,
      }),
    );
  } finally {
    await dc(['up', '-d', '--no-deps', '--wait', 'db']);
    await dc(['start', ...services]);
    if (active == 't|t') await activate();
  }
}

Future<void> restore(
  String directory,
  String identity,
  String keyIdentity,
  String name,
) async {
  final manifest =
      jsonDecode(File('$directory/complete.json').readAsStringSync()) as Map;
  if (manifest['image'] != postgresImage ||
      !RegExp(r'^[a-z][a-z0-9-]{1,40}$').hasMatch(name)) {
    throw StateError('Incompatible snapshot or project');
  }
  if (_settings.any(
    (path) =>
        FileSystemEntity.typeSync(path, followLinks: false) !=
        FileSystemEntityType.notFound,
  )) {
    throw StateError('Restore in a separate, unconfigured checkout.');
  }
  for (final kind in ['keys', 'data']) {
    final archive = File('$directory/$kind.tar.age');
    if ((await sha256.bind(archive.openRead()).single).toString() !=
        manifest['sha256'][kind]) {
      throw StateError('Inconsistent archive pair');
    }
  }
  // Only empty, newly allocated volumes may receive backup data.
  final existing = (await run('docker', ['volume', 'ls', '-q'])).split('\n');
  final fresh = [
    '${name}_postgres_data',
    '${name}_postgres_config',
    '${name}_lightning_data',
  ];
  if (fresh.any(existing.contains)) {
    throw StateError('Restore requires fresh volumes.');
  }
  await run('docker', ['network', 'create', '${name}_private']);
  for (final volume in fresh) {
    await run('docker', ['volume', 'create', volume]);
  }
  final staging = Directory.current.createTempSync('.env.restore-');
  try {
    for (final keys in [true, false]) {
      final archive = keys ? 'keys' : 'data';
      await _pipe([
        'age',
        '-d',
        '-i',
        keys ? keyIdentity : identity,
        '$directory/$archive.tar.age',
      ], _tar(keys: keys, restore: true, names: fresh, staging: staging));
    }
    for (final path in _settings) {
      final name = '${staging.path}/$path';
      if (FileSystemEntity.typeSync(name, followLinks: false) !=
          FileSystemEntityType.file) {
        throw StateError('Incomplete settings');
      }
      privateFile(path, File(name).readAsStringSync());
    }
  } finally {
    staging.deleteSync(recursive: true);
  }
  final config = readEnv('host');
  if (config['COMPOSE_PROJECT_NAME'] != manifest['project']) {
    throw StateError('Mismatched snapshot');
  }
  config.addAll({
    'COMPOSE_PROJECT_NAME': name,
    'SUPABASE_NETWORK': '${name}_private',
    'POSTGRES_DATA_VOLUME': fresh.first,
    'POSTGRES_CONFIG_VOLUME': fresh[1],
  });
  File('.env.host').writeAsStringSync(
    config.entries.map((e) => "${e.key}=${envValue(e.value)}\n").join(),
    flush: true,
  );
  stdout.writeln(
    'Restored offline. Verify database, settings and private host paths before starting anything.',
  );
}
