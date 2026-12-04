enum CardSetupStatus { unregistered, pending, registered, needsCard }

class BillingStatus {
  const BillingStatus({
    required this.billingEnabled,
    this.monthlyUsage,
    this.monthlyUsageUnavailable = false,
    required this.canStartCi,
    required this.blockReason,
    required this.canManageBilling,
    this.cardSetupStatus,
  });

  factory BillingStatus.fromJson(Map<String, dynamic> json) {
    final monthlyUsage = BillingMonthlyUsage.tryParse(json['monthlyUsage']);
    return BillingStatus(
      billingEnabled: json['billingEnabled'] as bool,
      monthlyUsage: monthlyUsage,
      monthlyUsageUnavailable:
          json.containsKey('monthlyUsage') && monthlyUsage == null,
      canStartCi: json['canStartCi'] as bool,
      blockReason: json['blockReason'] as String,
      canManageBilling: json['canManageBilling'] as bool,
      cardSetupStatus: switch (json['cardSetupStatus']) {
        'unregistered' => CardSetupStatus.unregistered,
        'pending' => CardSetupStatus.pending,
        'registered' => CardSetupStatus.registered,
        'needs_card' => CardSetupStatus.needsCard,
        _ => null,
      },
    );
  }

  final bool billingEnabled;
  final BillingMonthlyUsage? monthlyUsage;
  final bool monthlyUsageUnavailable;
  bool get showsMonthlyUsage => monthlyUsage != null || monthlyUsageUnavailable;
  final bool canStartCi;
  final String blockReason;
  final bool canManageBilling;
  final CardSetupStatus? cardSetupStatus;
  bool get canSetupCard =>
      cardSetupStatus == CardSetupStatus.unregistered ||
      cardSetupStatus == CardSetupStatus.pending;
}

class BillingMonthlyUsage {
  const BillingMonthlyUsage({
    required this.month,
    required this.billableMinutes,
    required this.amountJpyTaxIncluded,
    required this.nextInvoiceDate,
  });

  final String month;
  final String billableMinutes;
  final String amountJpyTaxIncluded;
  final String nextInvoiceDate;

  static BillingMonthlyUsage? tryParse(Object? value) {
    if (value case {
      'month': final String month,
      'billableMinutes': final String minutes,
      'amountJpyTaxIncluded': final String amount,
      'nextInvoiceDate': final String nextDate,
    }) {
      if (RegExp(r'^\d{4}-(0[1-9]|1[012])$').hasMatch(month) &&
          RegExp(r'^\d{4}-(0[1-9]|1[012])-01$').hasMatch(nextDate) &&
          RegExp(r'^\d+$').hasMatch(minutes) &&
          RegExp(r'^\d+$').hasMatch(amount)) {
        return BillingMonthlyUsage(
          month: month,
          billableMinutes: minutes,
          amountJpyTaxIncluded: amount,
          nextInvoiceDate: nextDate,
        );
      }
    }
    return null;
  }
}
