import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart' show addTearDown;

const openciIntegrationTest = OpenCIIntegrationTest._();

final class OpenCIIntegrationTest {
  const OpenCIIntegrationTest._();

  Future<void> initialized() async {
    const asset = String.fromEnvironment('APKSIM_CA_ASSET');
    if (asset.isEmpty) return;
    final bundle = await rootBundle.load(asset);
    final roots = SecurityContext()
      ..setTrustedCertificatesBytes(
        bundle.buffer.asUint8List(bundle.offsetInBytes, bundle.lengthInBytes),
      );
    final previous = HttpOverrides.current;
    HttpOverrides.global = _ApksimHttpOverrides(roots);
    addTearDown(() => HttpOverrides.global = previous);
  }
}

class _ApksimHttpOverrides extends HttpOverrides {
  _ApksimHttpOverrides(this.roots);

  final SecurityContext roots;

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context ?? roots);
}
