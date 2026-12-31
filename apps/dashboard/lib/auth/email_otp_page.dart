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
    final label = switch ((signedIn, verifying)) {
      (true, _) => t.settings.logout,
      (_, true) => t.auth.login,
      _ => t.settings.sendVerificationEmail,
    };

    bool canSubmit() {
      if (busy.value) return false;
      if (signedIn) return true;
      if (verifying) return input.text.length == 6;
      return agreed.value && input.text.contains('@');
    }

    Future<void> submit() async {
      if (!canSubmit()) return;
      final value = input.text.trim();
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      busy.value = true;
      try {
        if (signedIn) {
          await auth.signOut();
        } else if (verifying) {
          final result = await auth.verifyOTP(
            email: email.value,
            token: value,
            type: OtpType.email,
          );
          if (result.session == null) throw AuthSessionMissingException();
        } else {
          await auth.signInWithOtp(email: value);
        }
        if (!context.mounted) return;
        input.clear();
        email.value = signedIn || verifying ? null : value;
      } catch (error) {
        if (!context.mounted) return;
        if (verifying) input.clear();
        context.showSnackBarMessage(
          error is AuthException && error.statusCode == '429'
              ? t.settings.emailVerificationRateLimited
              : t.auth.operationFailed,
        );
      } finally {
        if (context.mounted) busy.value = false;
      }
    }

    final form = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: [
        Text('GenuineCI', style: Theme.of(context).textTheme.headlineSmall),
        if (signedIn)
          Text(session.user.email ?? '')
        else ...[
          if (verifying) Text(t.settings.verificationEmailSent),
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
              onSubmitted: (_) => submit(),
            ),
          ),
          if (verifying)
            TextButton(
              onPressed: busy.value
                  ? null
                  : () {
                      input.text = email.value!;
                      email.value = null;
                    },
              child: Text(t.common.cancel),
            )
          else
            Row(
              children: [
                Checkbox(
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
          onPressed: canSubmit() ? submit : null,
          child: Text(busy.value ? t.common.loading : label),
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
