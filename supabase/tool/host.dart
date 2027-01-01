import 'dart:io';
import 'host/compose.dart';
import 'host/deploy.dart';
import 'host/release.dart';
import 'host/settings.dart';
import 'host/snapshot.dart';
import 'host/transfer.dart';

Future<void> main(List<String> args) async {
  if (args.isEmpty || !File('runtime/compose.yaml').existsSync()) {
    throw ArgumentError('Run from supabase/. See runtime/README.md.');
  }
  switch (args.first) {
    case 'import':
    case 'cutover':
      await transfer(args);
    case 'configure':
      configure(args[1]);
    case 'init':
      await initialize();
    case 'migrate':
      await migrate();
    case 'check':
      await verifyHost();
    case 'pause':
      await drain();
    case 'activate':
      await activate();
    case 'update':
      await update();
    case 'deploy':
      await deploy();
    case 'buckets':
      await buckets();
    case 'probe':
      await probeGateway();
    case 'backup':
      final env = Platform.environment;
      final date = DateTime.now().toUtc().toIso8601String().replaceAll(
        ':',
        '-',
      );
      await snapshot(
        '${env['GENUINECI_BACKUP_DIR']!}/$date',
        env['GENUINECI_DATA_RECIPIENT']!,
        env['GENUINECI_KEY_RECIPIENT']!,
      );
    case 'snapshot':
      await snapshot(args[1], args[2], args[3]);
    case 'restore':
      await restore(args[1], args[2], args[3], args[4]);
    default:
      throw ArgumentError('Unknown host command');
  }
}
