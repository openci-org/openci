import 'package:dashboard/app_strings.dart';
import 'package:dashboard/settings/language_selector.dart';
import 'package:dashboard/utilities/snack_bar_extension.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

class EmailOtpPage extends HookWidget {
  const EmailOtpPage({super.key, required this.auth});

  final GoTrueClient auth;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final input = useListenable(useTextEditingController());
    final email = useState<String?>(null);
    final busy = useState(false);
    final agreed = useState(true);
    final verifying = email.value != null;
    final changes = useMemoized(() => auth.onAuthStateChange, [auth]);
    final state = useStream(changes);
    final session = state.data?.session ?? auth.currentSession;
    final signedIn = session != null && !session.isExpired;

    Future<void> sendCode() async {
      final address = email.value ?? input.text.trim();
      if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(address)) {
        context.showSnackBarMessage(t.team.enterValidEmail);
        return;
      }
      await auth.signInWithOtp(email: address);
      if (!context.mounted) return;
      input.clear();
      email.value = address;
      if (verifying) {
        context.showSnackBarMessage(t.settings.verificationEmailSent);
      }
    }

    Future<void> verifyCode() async {
      final token = input.text;
      input.clear();
      final result = await auth.verifyOTP(
        email: email.value,
        token: token,
        type: OtpType.email,
      );
      if (result.session == null) throw AuthSessionMissingException();
      if (context.mounted) email.value = null;
    }

    Future<void> run(Future<void> Function() action) async {
      if (busy.value) return;
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      busy.value = true;
      try {
        await action();
      } catch (error) {
        if (!context.mounted) return;
        context.showSnackBarMessage(switch (error) {
          AuthException(statusCode: '429') =>
            t.settings.emailVerificationRateLimited,
          AuthException(code: 'otp_expired') =>
            t.settings.emailVerificationFailed,
          AuthRetryableFetchException() => t.common.networkFailed,
          _ => t.auth.operationFailed,
        });
      } finally {
        if (context.mounted) busy.value = false;
      }
    }

    final (label, action) = switch ((signedIn, verifying)) {
      (true, _) => (t.settings.logout, auth.signOut),
      (_, true) => (t.auth.login, verifyCode),
      _ => (t.settings.sendVerificationEmail, sendCode),
    };

    bool canSubmit() {
      if (busy.value) return false;
      if (signedIn) return true;
      if (verifying) return input.text.length == 6;
      return agreed.value && input.text.trim().isNotEmpty;
    }

    final form = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: [
        Text(
          'GenuineCI',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        if (signedIn)
          Text(session.user.email ?? '')
        else ...[
          if (verifying) ...[
            Text(t.settings.verificationEmailSent),
            Text(email.value!, style: Theme.of(context).textTheme.titleSmall),
          ],
          AutofillGroup(
            key: ValueKey(verifying),
            onDisposeAction: AutofillContextAction.cancel,
            child: TextField(
              controller: input,
              enabled: !busy.value,
              autofocus: verifying,
              decoration: InputDecoration(
                labelText: verifying ? 'OTP' : t.auth.email,
              ),
              keyboardType: verifying
                  ? TextInputType.number
                  : TextInputType.emailAddress,
              autofillHints: [
                verifying ? AutofillHints.oneTimeCode : AutofillHints.email,
              ],
              obscureText: verifying,
              maxLength: verifying ? 6 : null,
              inputFormatters: verifying
                  ? [FilteringTextInputFormatter.digitsOnly]
                  : null,
              textInputAction: verifying
                  ? TextInputAction.done
                  : TextInputAction.send,
              onSubmitted: (_) async {
                if (canSubmit()) await run(action);
              },
            ),
          ),
          if (!verifying)
            Row(
              children: [
                Checkbox(
                  semanticLabel: t.auth.termsOfService,
                  value: agreed.value,
                  onChanged: busy.value ? null : (v) => agreed.value = v!,
                ),
                Flexible(
                  child: TextButton(
                    onPressed: () => launchUrl(
                      Uri.parse('https://openci.org/terms-of-service'),
                    ),
                    child: Text(t.auth.termsOfService),
                  ),
                ),
              ],
            ),
        ],
        FilledButton(
          onPressed: canSubmit() ? () => run(action) : null,
          child: Text(busy.value ? t.common.loading : label),
        ),
        if (verifying && !signedIn)
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            children: [
              TextButton(
                onPressed: busy.value
                    ? null
                    : () {
                        input.text = email.value!;
                        email.value = null;
                      },
                child: Text(t.common.cancel),
              ),
              TextButton.icon(
                onPressed: busy.value ? null : () => run(sendCode),
                icon: const Icon(Icons.refresh),
                label: Text(t.settings.sendVerificationEmail),
              ),
            ],
          ),
        const LanguageSelector(),
      ],
    );
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: form,
          ),
        ),
      ),
    );
  }
}
