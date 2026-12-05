import 'package:intl/intl.dart';

/// Autopay vs manual pay for the workspace's plan.
///
/// Mirrors `AutopayState` in apps/api/src/subscription/services/autopay.service.ts.
/// The switch shows what the SERVER says: a mandate is only "on" once Razorpay
/// has authorised it, so tapping the switch never flips it locally.
class AutopayState {
  const AutopayState({
    required this.enabled,
    required this.status,
    required this.available,
    this.unavailableReason,
    this.planDisplayName,
    this.billingCycle,
    this.amountPaise,
    this.nextChargeAt,
    this.periodEndsAt,
  });

  final bool enabled;

  /// off | pending | active | halted
  final String status;
  final bool available;
  final String? unavailableReason;
  final String? planDisplayName;

  /// monthly | yearly
  final String? billingCycle;
  final int? amountPaise;
  final DateTime? nextChargeAt;
  final DateTime? periodEndsAt;

  factory AutopayState.fromJson(Map<String, dynamic> j) => AutopayState(
        enabled: j['enabled'] == true,
        status: (j['status'] as String?) ?? 'off',
        available: j['available'] == true,
        unavailableReason: j['unavailableReason'] as String?,
        planDisplayName: j['planDisplayName'] as String?,
        billingCycle: j['billingCycle'] as String?,
        amountPaise: (j['amountPaise'] as num?)?.toInt(),
        nextChargeAt: _date(j['nextChargeAt']),
        periodEndsAt: _date(j['periodEndsAt']),
      );

  static DateTime? _date(Object? v) =>
      v is String ? DateTime.tryParse(v)?.toLocal() : null;

  String get per => billingCycle == 'yearly' ? 'year' : 'month';

  /// "₹300" — what each cycle charges.
  String get price => formatRupees(amountPaise);

  /// The one line under the switch explaining what happens next.
  String get summary {
    switch (status) {
      case 'active':
        return nextChargeAt != null
            ? 'Autopay is on. $price will be charged automatically on '
                '${formatDay(nextChargeAt!)}, then every $per.'
            : 'Autopay is on. $price is charged automatically every $per.';
      case 'pending':
        return 'Autopay setup was started but not authorised. '
            'Turn it on again to finish.';
      case 'halted':
        return 'Autopay stopped after repeated failed payments. Pay manually '
            'from the web dashboard, or turn autopay on again.';
      default:
        if (!available) return unavailableReason ?? 'Autopay is not available.';
        return periodEndsAt != null
            ? 'Manual pay. Your current period ends on '
                '${formatDay(periodEndsAt!)}; pay again before then, or turn on autopay.'
            : 'Manual pay. You pay each period yourself.';
    }
  }

  /// The switch can be tapped: to turn ON it must be available, and an
  /// existing mandate can always be turned OFF.
  bool get canToggle => enabled || available;
}

String formatRupees(int? paise) {
  if (paise == null) return '';
  final f = NumberFormat.decimalPattern('en_IN');
  final rupees = paise / 100;
  return '₹${f.format(rupees == rupees.roundToDouble() ? rupees.round() : rupees)}';
}

String formatDay(DateTime d) => DateFormat('d MMM yyyy').format(d);
