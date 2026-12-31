@TestOn('browser')
library;

import 'dart:js_interop';

import 'package:dashboard/github/github_auth_web.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';
import 'package:web/web.dart' as web;

class _Launcher extends UrlLauncherPlatform {
  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    final state = Uri.parse(url).queryParameters['state'];
    final channel = web.BroadcastChannel('genuineci.github.$state');
    channel.postMessage(
      '${Uri.base.origin}/github-auth.html#state=$state&code=example'.toJS,
    );
    channel.close();
    return true;
  }
}

void main() {
  test('Web callbacks are scoped to the tab’s authorization attempt', () async {
    final original = UrlLauncherPlatform.instance;
    addTearDown(() => UrlLauncherPlatform.instance = original);
    UrlLauncherPlatform.instance = _Launcher();
    final replies = await Future.wait([
      for (final state in ['first', 'second'])
        openGitHub(Uri.https('example.test', '/authorize', {'state': state})),
    ]);
    expect(replies.map((url) => url.fragment), [
      'state=first&code=example',
      'state=second&code=example',
    ]);
  });
}
