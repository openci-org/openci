import 'dart:async';

import 'package:dashboard/app_strings.dart';
import 'package:dashboard/auth/otp_field.dart';
import 'package:dashboard/settings/language_selector.dart';
import 'package:dashboard/utilities/snack_bar_extension.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

enum _CodeStatus { sent, invalid, resent }

class EmailOtpPage extends HookWidget {
  const EmailOtpPage({super.key, required this.auth});

  final GoTrueClient auth;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final theme = Theme.of(context);
    final addressInput = useListenable(useTextEditingController());
    final codeInput = useListenable(useTextEditingController());
    final email = useState<String?>(null);
    final busy = useState(false);
    final agreed = useState(true);
    final registering = useState(true);
    final status = useState(_CodeStatus.sent);
    final verifying = email.value != null;
    final isEntry = registering.value && !verifying;

    useEffect(() {
      if (status.value != _CodeStatus.resent) return null;
      final timer = Timer(const Duration(seconds: 4), () {
        status.value = _CodeStatus.sent;
      });
      return timer.cancel;
    }, [status.value]);

    void goBack() {
      if (busy.value) return;
      if (verifying) {
        codeInput.clear();
        email.value = null;
        status.value = _CodeStatus.sent;
      } else {
        registering.value = !registering.value;
      }
    }

    Future<void> sendCode() async {
      final address = email.value ?? addressInput.text.trim();
      if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(address)) {
        context.showSnackBarMessage(t.team.enterValidEmail);
        return;
      }
      await auth.signInWithOtp(
        email: address,
        shouldCreateUser: registering.value,
      );
      if (!context.mounted) return;
      codeInput.clear();
      email.value = address;
      status.value = verifying ? _CodeStatus.resent : _CodeStatus.sent;
    }

    Future<void> verifyCode() async {
      final token = codeInput.text;
      codeInput.clear();
      final result = await auth.verifyOTP(
        email: email.value,
        token: token,
        type: OtpType.email,
      );
      if (result.session == null) throw AuthSessionMissingException();
    }

    Future<void> run(Future<void> Function() action) async {
      if (busy.value) return;
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      busy.value = true;
      try {
        await action();
      } catch (error) {
        if (!context.mounted) return;
        if (verifying &&
            error is AuthException &&
            error.code == 'otp_expired') {
          status.value = _CodeStatus.invalid;
          return;
        }
        context.showSnackBarMessage(switch (error) {
          AuthException(statusCode: '429') =>
            t.settings.emailVerificationRateLimited,
          AuthRetryableFetchException() => t.common.networkFailed,
          _ => t.auth.operationFailed,
        });
      } finally {
        if (context.mounted) busy.value = false;
      }
    }

    bool canSubmit() {
      if (busy.value) return false;
      if (verifying) return codeInput.text.length == OtpField.length;
      return (!registering.value || agreed.value) &&
          addressInput.text.trim().isNotEmpty;
    }

    void submit() {
      if (canSubmit()) unawaited(run(verifying ? verifyCode : sendCode));
    }

    final (heading, hint, label) = switch ((verifying, registering.value)) {
      (false, true) => (
        t.auth.createAccount,
        t.auth.otpTeamHint,
        t.settings.sendVerificationEmail,
      ),
      (false, false) => (
        t.auth.welcomeBack,
        t.auth.signInHint,
        t.settings.sendVerificationEmail,
      ),
      (true, final signup) => (
        t.auth.enterCode,
        t.auth.codeSent,
        signup ? t.auth.verifyRegistration : t.auth.login,
      ),
    };

    final form = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          heading,
          style: theme.textTheme.headlineMedium?.copyWith(
            fontWeight: FontWeight.w500,
          ),
        ),
        SizedBox(height: verifying ? 10 : 12),
        Text(
          hint,
          style: theme.textTheme.bodyLarge?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        if (verifying) ...[
          const SizedBox(height: 10),
          Row(
            spacing: 10,
            children: [
              Icon(
                Icons.mail,
                size: 22,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              Expanded(
                child: Text(
                  email.value!,
                  style: theme.textTheme.bodyLarge,
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 22),
                ),
                onPressed: busy.value ? null : goBack,
                child: Text(t.auth.changeEmail),
              ),
            ],
          ),
        ],
        const SizedBox(height: 28),
        AutofillGroup(
          onDisposeAction: AutofillContextAction.cancel,
          child: verifying
              ? OtpField(
                  controller: codeInput,
                  readOnly: busy.value,
                  invalid: status.value == _CodeStatus.invalid,
                  onChanged: () => status.value = _CodeStatus.sent,
                  onSubmitted: submit,
                )
              : TextField(
                  controller: addressInput,
                  enabled: !busy.value,
                  decoration: InputDecoration(
                    labelText: t.auth.email,
                    prefixIconConstraints: const BoxConstraints(minWidth: 52),
                    prefixIcon: const Padding(
                      padding: EdgeInsets.only(left: 4),
                      child: Icon(Icons.mail),
                    ),
                  ),
                  keyboardType: TextInputType.emailAddress,
                  autofillHints: const [AutofillHints.email],
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => submit(),
                ),
        ),
        if (verifying) ...[
          const SizedBox(height: 10),
          _CodeHint(status.value),
          const SizedBox(height: 28),
        ] else if (registering.value) ...[
          const SizedBox(height: 8),
          _Terms(
            agreed: agreed.value,
            onChanged: busy.value ? null : (value) => agreed.value = value!,
          ),
          const SizedBox(height: 8),
        ] else
          const SizedBox(height: 20),
        FilledButton(
          onPressed: canSubmit() ? submit : null,
          child: Text(busy.value ? t.common.loading : label),
        ),
        if (verifying) ...[
          const SizedBox(height: 8),
          if (status.value == _CodeStatus.resent)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Text(
                t.auth.checkInbox,
                textAlign: TextAlign.center,
              ),
            )
          else
            TextButton(
              onPressed: busy.value ? null : () => run(sendCode),
              child: Text(t.auth.resendCode),
            ),
        ] else ...[
          const SizedBox(height: 28),
          if (registering.value) ...[
            const Divider(height: 1),
            const SizedBox(height: 8),
          ],
          TextButton(
            onPressed: busy.value ? null : goBack,
            child: Text(
              registering.value
                  ? t.auth.switchToLogin
                  : t.auth.switchToRegister,
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ],
    );

    return PopScope(
      canPop: isEntry && !busy.value,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !isEntry) goBack();
      },
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          leadingWidth: 56,
          leading: isEntry
              ? null
              : Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: IconButton(
                    tooltip: MaterialLocalizations.of(
                      context,
                    ).backButtonTooltip,
                    icon: const Icon(Icons.arrow_back),
                    onPressed: busy.value ? null : goBack,
                  ),
                ),
          toolbarHeight: isEntry ? 56 : 64,
          centerTitle: false,
          titleSpacing: isEntry ? 24 : 8,
          title: isEntry
              ? Text(
                  'GenuineCI',
                  style: theme.textTheme.titleLarge?.copyWith(
                    color: theme.colorScheme.primary,
                    fontWeight: FontWeight.w500,
                  ),
                )
              : Text(registering.value ? t.auth.register : t.auth.login),
          actions: [
            IconButton(
              tooltip: t.language.label,
              icon: const Icon(Icons.language),
              onPressed: () => showLanguageSelector(context),
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Align(
            alignment: Alignment.topCenter,
            child: SingleChildScrollView(
              key: ValueKey((registering.value, verifying)),
              padding: EdgeInsets.fromLTRB(20, isEntry ? 72 : 64, 20, 24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 380),
                child: form,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Terms extends StatelessWidget {
  const _Terms({required this.agreed, required this.onChanged});

  final bool agreed;
  final ValueChanged<bool?>? onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = context.t.auth;
    final agreement = t.termsAgreement(terms: t.termsOfService);
    final parts = agreement.split(t.termsOfService);
    return Row(
      children: [
        Checkbox(semanticLabel: agreement, value: agreed, onChanged: onChanged),
        Flexible(
          child: TextButton(
            style: TextButton.styleFrom(padding: EdgeInsets.zero),
            onPressed: () => launchUrl(
              Uri.parse('https://openci.org/terms-of-service'),
            ),
            child: Text.rich(
              TextSpan(
                style: theme.textTheme.bodyMedium,
                children: [
                  TextSpan(text: parts.first),
                  TextSpan(
                    text: t.termsOfService,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: theme.colorScheme.primary,
                    ),
                  ),
                  TextSpan(text: parts.last),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _CodeHint extends StatelessWidget {
  const _CodeHint(this.status);

  final _CodeStatus status;

  @override
  Widget build(BuildContext context) {
    final t = context.t.auth;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final (icon, color, message) = switch (status) {
      _CodeStatus.sent => (null, colors.onSurfaceVariant, t.codeExpiry),
      _CodeStatus.invalid => (Icons.error_outline, colors.error, t.invalidCode),
      _CodeStatus.resent => (
        Icons.check_circle_outline,
        colors.primary,
        t.codeResent,
      ),
    };
    return Semantics(
      liveRegion: true,
      child: Row(
        spacing: 6,
        children: [
          if (icon != null) Icon(icon, size: 18, color: color),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodyMedium?.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }
}
