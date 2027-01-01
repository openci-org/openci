import 'package:dashboard/app_strings.dart';
import 'package:dashboard/billing/billing_error_message.dart';
import 'package:dashboard/billing/billing_page_restore.dart';
import 'package:dashboard/billing/billing_response.dart';
import 'package:dashboard/billing/billing_status.dart';
import 'package:dashboard/billing/billing_view.dart';
import 'package:dashboard/deployment_mode.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

final supabaseBillingUriProvider = Provider<Uri?>(
  (_) =>
      kIsWeb &&
          !selfHostedDeployment &&
          const bool.fromEnvironment('GENUINECI_CLOUD_BILLING')
      ? Uri.base
      : null,
);

class SupabaseBillingPage extends HookWidget {
  const SupabaseBillingPage({
    super.key,
    required this.client,
    required this.teamId,
    required this.teamName,
    this.returnedFromStripe = false,
  });

  final SupabaseClient client;
  final String teamId;
  final String teamName;
  final bool returnedFromStripe;

  @override
  Widget build(BuildContext context) {
    final user = client.auth.currentUser?.id;
    final refresh = useState(0);
    final pending = useState(false);
    final failure = useState<Object?>(null);
    final generation = useRef(0);

    void reload() {
      generation.value++;
      pending.value = false;
      failure.value = null;
      refresh.value++;
    }

    useEffect(() {
      final stop = listenForBillingPageRestore(reload);
      return () {
        generation.value++;
        stop();
      };
    }, [client, teamId, user]);

    Future<Map<String, dynamic>> call(String action) async {
      if (user == null || user != client.auth.currentUser?.id) {
        throw const BillingException('authentication_required');
      }
      try {
        final response = await client.functions.invoke(
          'billing',
          body: {
            'teamId': teamId,
            'action': action,
            if (action == 'setupCard') 'termsVersion': cardTermsVersion,
          },
        );
        if (user != client.auth.currentUser?.id) {
          throw const BillingException('context_changed');
        }
        return response.data as Map<String, dynamic>;
      } on FunctionException catch (error) {
        throw BillingException(switch (error.status) {
          401 => 'authentication_required',
          403 => 'forbidden',
          _ => 'billing_unavailable',
        });
      }
    }

    final request = useMemoized(
      () async => BillingStatus.fromJson(await call('status')),
      [client, teamId, user, refresh.value],
    );
    final result = useFuture(request, preserveState: false);

    Future<void> open(String action) async {
      if (pending.value) return;
      final ticket = ++generation.value;
      pending.value = true;
      failure.value = null;
      try {
        final body = await call(action);
        if (!context.mounted || generation.value != ticket) return;
        final uri = billingRedirect(action, body);
        if (uri == null) {
          reload();
        } else if (!await launchUrl(uri, webOnlyWindowName: '_self')) {
          throw const BillingException('launch_failed');
        }
      } catch (error) {
        if (context.mounted && generation.value == ticket) {
          failure.value = error;
        }
      } finally {
        if (context.mounted && generation.value == ticket) {
          pending.value = false;
        }
      }
    }

    final t = context.t;
    return Scaffold(
      appBar: AppBar(title: Text(t.billing.title)),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: switch (result) {
            AsyncSnapshot(data: final status?) => BillingView(
              teamName: teamName,
              status: status,
              returnedFromStripe: returnedFromStripe,
              pending: pending.value,
              error: failure.value == null
                  ? null
                  : billingErrorMessage(failure.value!, strings: t),
              onPortal: () => open('portal'),
              onSetupCard: () => open('setupCard'),
              onReload: reload,
            ),
            AsyncSnapshot(error: final error?) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(billingErrorMessage(error, strings: t)),
                TextButton(onPressed: reload, child: Text(t.common.reload)),
              ],
            ),
            _ => const CircularProgressIndicator(),
          },
        ),
      ),
    );
  }
}
