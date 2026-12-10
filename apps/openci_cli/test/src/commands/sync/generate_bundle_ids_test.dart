import 'dart:io';

import 'package:openci_cli_plus/src/commands/sync/generate_bundle_ids.dart';
import 'package:test/test.dart';

void main() {
  test(
    'generated accessors preserve each exact ID and shared prefixes',
    () async {
      final dir = await Directory.systemTemp.createTemp('bundle-ids-');
      addTearDown(() => dir.delete(recursive: true));
      final source = generateBundleIds({
        'org.acme',
        'org.acme.prod',
        'org.acme.my-app',
      });
      final file = File('${dir.path}/check.dart');
      await file.writeAsString("""
$source
void main() {
  final ids = <String>[BundleIds.org.acme, BundleIds.org.acme.prod, BundleIds.org.acme.my_app];
  print(ids.join(','));
}
""");
      final result = await Process.run(Platform.resolvedExecutable, [
        file.path,
      ]);
      expect(result.exitCode, 0, reason: result.stderr.toString());
      expect(
        result.stdout.toString().trim(),
        'org.acme,org.acme.prod,org.acme.my-app',
      );
    },
  );
}
