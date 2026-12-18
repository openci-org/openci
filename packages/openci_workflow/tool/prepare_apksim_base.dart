import 'dart:io';

import 'package:openci_workflow/src/apksim_base_apk.dart';

/// Run from the SDK checkout with Info-ZIP's zip and unzip on PATH.
/// The output is private, unsigned, and requires a new kernel before signing.
Future<void> main(List<String> args) async {
  if (args.length != 3) {
    stderr.writeln(
      'Usage: dart run tool/prepare_apksim_base.dart '
      '<app-debug.apk> <new-base.apk> <android-build-tools-directory>',
    );
    exitCode = 64;
    return;
  }
  await prepareApksimBaseApk(
    apk: File(args[0]),
    output: File(args[1]),
    buildTools: Directory(args[2]),
  );
}
