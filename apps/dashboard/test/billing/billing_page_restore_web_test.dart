@TestOn('browser')
library;

import 'package:dashboard/billing/billing_page_restore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:web/web.dart' as web;

void main() {
  test('only a cached page restore refreshes billing, until disposal', () {
    var reads = 0;
    final stop = listenForBillingPageRestore(() => reads++);

    void showPage({required bool persisted}) {
      web.window.dispatchEvent(
        web.PageTransitionEvent(
          'pageshow',
          web.PageTransitionEventInit(persisted: persisted),
        ),
      );
    }

    showPage(persisted: false);
    expect(reads, 0);
    showPage(persisted: true);
    expect(reads, 1);
    stop();
    showPage(persisted: true);
    expect(reads, 1);
  });
}
