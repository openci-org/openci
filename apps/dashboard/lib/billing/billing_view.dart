import 'package:dashboard/app_strings.dart';
import 'package:dashboard/billing/billing_status.dart';
import 'package:dashboard/team/supabase_team_card.dart';
import 'package:material_ui/material_ui.dart';

class BillingView extends StatelessWidget {
  const BillingView({
    required this.teamName,
    required this.status,
    required this.onPortal,
    required this.onSetupCard,
    required this.onReload,
    this.pending = false,
    this.returnedFromStripe = false,
    this.error,
    super.key,
  });

  final String teamName;
  final BillingStatus status;
  final VoidCallback onPortal;
  final VoidCallback onSetupCard;
  final VoidCallback onReload;
  final bool pending;
  final bool returnedFromStripe;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final t = context.t.billing;
    final usage = status.billingEnabled ? status.monthlyUsage : null;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 28),
          child: Row(
            children: [
              Icon(
                Icons.groups_outlined,
                size: 22,
                color: colors.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(teamName, style: theme.textTheme.titleSmall),
              ),
              if (usage != null) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    MaterialLocalizations.of(context).formatMonthYear(
                      DateTime.parse('${usage.month}-01'),
                    ),
                    textAlign: TextAlign.end,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 18),
        if (!status.billingEnabled)
          Text(t.disabled)
        else ...[
          if (returnedFromStripe) ...[
            _Note(Icons.info_outline, t.returnedFromStripe),
            const SizedBox(height: 18),
          ],
          if (usage != null) ...[
            _UsageSummary(usage: usage),
            const SizedBox(height: 18),
          ] else if (status.showsMonthlyUsage) ...[
            _Note(Icons.error_outline, t.usageUnavailable),
            const SizedBox(height: 18),
          ],
          if (status.cardSetupStatus != null) ...[
            Text(t.monthlyPostpaid, style: theme.textTheme.titleMedium),
            const SizedBox(height: 12),
          ],
          SupabaseTeamCard(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Note(
                    status.canStartCi
                        ? Icons.check_circle_outline
                        : Icons.info_outline,
                    status.canStartCi
                        ? t.ciAvailable
                        : _blockMessage(context, status),
                    emphasized: true,
                  ),
                  if (status.cardSetupStatus != null) ...[
                    const Divider(height: 28),
                    Text(t.monthlyExplanation),
                  ],
                ],
              ),
            ),
          ),
          if (usage != null) ...[
            const SizedBox(height: 18),
            _Note(Icons.description_outlined, t.usdExplanation),
          ],
          if (status.cardSetupStatus != null) ...[
            const SizedBox(height: 18),
            if (status.canSetupCard)
              FilledButton.icon(
                onPressed: pending ? null : () => _confirmCardSetup(context),
                icon: const Icon(Icons.credit_card_outlined, size: 18),
                label: Text(
                  status.cardSetupStatus == CardSetupStatus.pending
                      ? t.continueCardSetup
                      : t.setupCard,
                  textAlign: TextAlign.center,
                ),
              )
            else
              _Note(
                Icons.credit_card_outlined,
                status.cardSetupStatus == CardSetupStatus.registered
                    ? t.cardRegistered
                    : t.setCardInPortal,
                emphasized: true,
              ),
          ],
          if (status.canManageBilling) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: pending ? null : onPortal,
              icon: const Icon(Icons.open_in_new, size: 18),
              label: Text(t.openPortal, textAlign: TextAlign.center),
            ),
          ],
        ],
        if (pending) ...[
          const SizedBox(height: 16),
          const LinearProgressIndicator(),
          const SizedBox(height: 8),
          Text(t.openingStripe),
        ],
        if (error != null) ...[
          const SizedBox(height: 16),
          Semantics(
            liveRegion: true,
            child: Text(error!, style: TextStyle(color: colors.error)),
          ),
        ],
        const SizedBox(height: 16),
        TextButton.icon(
          onPressed: pending ? null : onReload,
          icon: const Icon(Icons.refresh),
          label: Text(context.t.common.reload),
        ),
      ],
    );
  }

  Future<void> _confirmCardSetup(BuildContext context) async {
    final agreed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        constraints: const BoxConstraints(maxWidth: 336),
        title: Text(context.t.billing.consentTitle),
        titleTextStyle: Theme.of(context).textTheme.titleLarge,
        content: Text(
          context.t.billing.consentMessage(teamName: teamName),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(context.t.common.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(context.t.billing.agreeAndContinue),
          ),
        ],
      ),
    );
    if (agreed == true && context.mounted) onSetupCard();
  }
}

class _UsageSummary extends StatelessWidget {
  const _UsageSummary({required this.usage});

  final BillingMonthlyUsage usage;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final t = context.t.billing;
    final date = t.nextInvoiceDate(
      date: usage.nextInvoiceDate.replaceAll('-', '/'),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: colors.primaryContainer,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [
                Text(
                  t.estimateLabel,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: colors.onPrimaryContainer,
                  ),
                ),
                Wrap(
                  spacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _Quantity(
                      value: usage.amountJpyTaxIncluded,
                      formatted: t.estimateValue(
                        amount: usage.amountJpyTaxIncluded,
                      ),
                      amount: true,
                    ),
                    TextButton.icon(
                      onPressed: () => _showCharges(context, date),
                      iconAlignment: IconAlignment.end,
                      icon: const Icon(Icons.chevron_right, size: 18),
                      label: Text(t.breakdown),
                    ),
                  ],
                ),
                _Note(Icons.schedule, date, onPrimaryContainer: true),
              ],
            ),
          ),
        ),
        const SizedBox(height: 18),
        SupabaseTeamCard(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircleAvatar(
                      backgroundColor: colors.primaryContainer,
                      foregroundColor: colors.onPrimaryContainer,
                      child: const Icon(Icons.schedule),
                    ),
                    const SizedBox(width: 12),
                    Flexible(
                      child: Text(
                        t.timeLabel,
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                  ],
                ),
                _Quantity(
                  value: usage.billableMinutes,
                  formatted: t.timeValue(minutes: usage.billableMinutes),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _showCharges(BuildContext context, String date) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final t = context.t.billing;
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: colors.surfaceContainerLow,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(t.breakdown, style: theme.textTheme.titleLarge),
                  ),
                  const CloseButton(),
                ],
              ),
              Text(t.monthlyUsage(month: usage.month)),
              const SizedBox(height: 16),
              Material(
                color: colors.surfaceContainerLowest,
                borderRadius: BorderRadius.circular(16),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        t.minutes(minutes: usage.billableMinutes),
                        style: theme.textTheme.titleMedium,
                      ),
                      const Divider(height: 28),
                      Text(t.monthlyExplanation),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Material(
                color: colors.primaryContainer,
                borderRadius: BorderRadius.circular(16),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    t.estimatedAmount(amount: usage.amountJpyTaxIncluded),
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: colors.onPrimaryContainer,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(date, style: theme.textTheme.titleSmall),
              const SizedBox(height: 4),
              Text(t.usdExplanation),
            ],
          ),
        ),
      ),
    );
  }
}

class _Quantity extends StatelessWidget {
  const _Quantity({
    required this.value,
    required this.formatted,
    this.amount = false,
  });

  final String value;
  final String formatted;
  final bool amount;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final index = formatted.indexOf(value);
    if (index == -1) return Text(formatted);
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: formatted.substring(0, index)),
          TextSpan(
            text: value,
            style: TextStyle(
              fontSize: amount ? 42 : 28,
              height: amount ? 58 / 42 : 36 / 28,
            ),
          ),
          TextSpan(text: formatted.substring(index + value.length)),
        ],
      ),
      style: TextStyle(
        color: amount ? colors.onPrimaryContainer : colors.onSurface,
        fontSize: amount ? 22 : 14,
        fontWeight: FontWeight.w500,
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(
    this.icon,
    this.label, {
    this.emphasized = false,
    this.onPrimaryContainer = false,
  });

  final IconData icon;
  final String label;
  final bool emphasized;
  final bool onPrimaryContainer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final foreground = onPrimaryContainer
        ? colors.onPrimaryContainer
        : colors.onSurfaceVariant;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          icon,
          size: emphasized ? 20 : 18,
          color: emphasized ? colors.primary : foreground,
        ),
        SizedBox(width: onPrimaryContainer ? 6 : 10),
        Expanded(
          child: Text(
            label,
            style:
                (emphasized
                        ? theme.textTheme.titleSmall
                        : theme.textTheme.bodyMedium)
                    ?.copyWith(color: foreground),
          ),
        ),
      ],
    );
  }
}

String _blockMessage(BuildContext context, BillingStatus status) =>
    switch (status.blockReason) {
      'payment_required' => context.t.billing.paymentRequired,
      'payment_pending' => context.t.billing.paymentPending,
      _ => context.t.billing.ciUnavailable,
    };
