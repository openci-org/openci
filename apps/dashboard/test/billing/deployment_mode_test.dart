import 'package:dashboard/billing/supabase_billing_page.dart';
import 'package:dashboard/deployment_mode.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('only opted-in cloud web builds expose Stripe billing', () {
    final container = ProviderContainer.test();
    const enabled = bool.fromEnvironment('GENUINECI_CLOUD_BILLING');
    expect(
      container.read(supabaseBillingUriProvider),
      kIsWeb && enabled && !selfHostedDeployment ? Uri.base : isNull,
    );
  });
}
