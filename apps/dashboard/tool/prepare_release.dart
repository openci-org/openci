import 'dart:convert';
import 'dart:io';

import '../../../openci/apps/dashboard/release_profile.dart';

// Local signed builds and the macOS archive must use the reviewed profile.
void main() {
  final file = File('build/dashboard-defines.json');
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(jsonEncode(dashboardRelease.defines));
}
