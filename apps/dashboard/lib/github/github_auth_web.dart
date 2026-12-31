import 'dart:async';
import 'dart:js_interop';

import 'package:url_launcher/url_launcher.dart';
import 'package:web/web.dart' as web;

// Use a channel per attempt. A late callback in another tab must never
// replace the current authorization or persist a code in browser storage.
Future<Uri> openGitHub(Uri url) async {
  final channel = web.BroadcastChannel(
    'genuineci.github.${url.queryParameters['state']}',
  );
  final callback = Completer<Uri>();
  try {
    channel.onmessage = ((web.MessageEvent event) {
      final value = event.data.dartify();
      if (value is String && !callback.isCompleted) {
        callback.complete(Uri.parse(value));
      }
    }).toJS;
    if (!await launchUrl(url, webOnlyWindowName: '_blank')) {
      throw StateError('Cannot open GitHub');
    }
    return await callback.future.timeout(const Duration(minutes: 10));
  } finally {
    channel.close();
  }
}
