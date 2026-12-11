import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/broadcast_compose.dart' show formatMinor;
import '../../core/theme.dart';
import '../../state/auth.dart';
import '../../ui/c2.dart';
import '../../ui/widgets.dart';

/// One receipt from GET /subscription/payments (migration 118): a plan
/// payment, an autopay renewal or an AI credit top-up.
class Payment {
  const Payment({
    required this.id,
    required this.receiptNumber,
    required this.kind,
    required this.description,
    required this.amountMinor,
    required this.currency,
    required this.gateway,
    required this.paidAt,
    this.gatewayPaymentId,
    this.periodStart,
    this.periodEnd,
  });
  final String id;
  final String receiptNumber;
  final String kind; // plan | renewal | ai_credits
  final String description;
  final int amountMinor;
  final String currency;
  final String gateway;
  final String? gatewayPaymentId;
  final DateTime paidAt;
  final DateTime? periodStart, periodEnd;

  factory Payment.fromJson(Map<String, dynamic> j) => Payment(
        id: j['id'] as String,
        receiptNumber: (j['receipt_number'] as String?) ?? '',
        kind: (j['kind'] as String?) ?? 'plan',
        description: (j['description'] as String?) ?? 'Payment',
        amountMinor: (j['amount_minor'] as num?)?.toInt() ?? 0,
        currency: (j['currency'] as String?) ?? 'INR',
        gateway: (j['gateway'] as String?) ?? 'razorpay',
        gatewayPaymentId: j['gateway_payment_id'] as String?,
        paidAt: DateTime.tryParse('${j['paid_at']}') ?? DateTime.now(),
        periodStart: DateTime.tryParse('${j['period_start']}'),
        periodEnd: DateTime.tryParse('${j['period_end']}'),
      );

  String get amount => formatMinor(amountMinor, currency);

  /// Plain text a customer can forward to their accountant.
  String receiptText(String workspace) => [
        'Converse360 payment receipt',
        'Receipt: $receiptNumber',
        'Workspace: $workspace',
        'Date: ${fmtDate(paidAt)}',
        'Item: $description',
        if (periodStart != null && periodEnd != null)
          'Period: ${fmtDate(periodStart)} to ${fmtDate(periodEnd)}',
        'Amount paid: $amount',
        'Paid via: ${gatewayLabel(gateway)}${gatewayPaymentId == null ? '' : ' ($gatewayPaymentId)'}',
        '',
        'This is a payment receipt, not a tax invoice.',
      ].join('\n');
}

String gatewayLabel(String g) => switch (g) {
      'stripe' => 'Stripe',
      'razorpay' => 'Razorpay',
      _ => g,
    };

/// Totals per currency: never add rupees to dollars.
Map<String, int> paymentTotals(Iterable<Payment> ps) {
  final out = <String, int>{};
  for (final p in ps) {
    out[p.currency] = (out[p.currency] ?? 0) + p.amountMinor;
  }
  return out;
}

final paymentsProvider = FutureProvider.autoDispose<List<Payment>>((ref) async {
  final accountId = ref.watch(accountIdProvider);
  if (accountId == null) return const [];
  final res = await ref.read(apiProvider).request('GET', '/subscription/payments')
      as Map<String, dynamic>;
  return [
    for (final p in (res['payments'] as List? ?? const []))
      Payment.fromJson(p as Map<String, dynamic>)
  ];
});

class PaymentsScreen extends ConsumerWidget {
  const PaymentsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final payments = ref.watch(paymentsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Payment history')),
      body: TabPage(
        onRefresh: () async {
          ref.invalidate(paymentsProvider);
          await ref.read(paymentsProvider.future);
        },
        children: [
          AsyncSection(
            payments,
            onRetry: () => ref.invalidate(paymentsProvider),
            data: (list) {
              if (list.isEmpty) {
                return const EmptyState(
                    'No payments recorded yet. Plan payments appear here from '
                    'this release on; AI credit top-ups appear from the start.');
              }
              final totals = paymentTotals(list);
              return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SoftCard(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Total paid',
                                style: TextStyle(color: C.muted, fontSize: 12)),
                            for (final e in totals.entries)
                              Text(formatMinor(e.value, e.key),
                                  style: const TextStyle(
                                      fontSize: 24,
                                      fontWeight: FontWeight.w800)),
                            Text('${list.length} payment${list.length == 1 ? '' : 's'}',
                                style: TextStyle(color: C.muted, fontSize: 12)),
                          ]),
                    ),
                    const SectionLabel('Receipts'),
                    MenuGroup([
                      for (final p in list)
                        MenuRow(
                          icon: p.kind == 'ai_credits'
                              ? Icons.auto_awesome
                              : p.kind == 'renewal'
                                  ? Icons.autorenew
                                  : Icons.receipt_long_outlined,
                          title: p.description,
                          subtitle: '${fmtDate(p.paidAt)} · ${p.receiptNumber}',
                          trailing: Text(p.amount,
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700)),
                          onTap: () => _showReceipt(context, ref, p),
                        ),
                    ]),
                  ]);
            },
          ),
          const SizedBox(height: 14),
          const Callout(
              'These are payment receipts. For a GST tax invoice, raise a '
              'support ticket with the receipt number.'),
        ],
      ),
    );
  }

  void _showReceipt(BuildContext context, WidgetRef ref, Payment p) {
    final workspace = ref.read(authProvider).workspace?.name ?? 'Workspace';
    showAppSheet<void>(
      context,
      builder: (_) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(p.amount,
                style:
                    const TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
            Text(p.description, style: TextStyle(color: C.muted)),
            const Divider(height: 26),
            KeyValueRow('Receipt', p.receiptNumber),
            KeyValueRow('Paid on', fmtDate(p.paidAt)),
            if (p.periodStart != null && p.periodEnd != null)
              KeyValueRow('Period',
                  '${fmtDate(p.periodStart)} - ${fmtDate(p.periodEnd)}'),
            KeyValueRow('Paid via', gatewayLabel(p.gateway)),
            if (p.gatewayPaymentId != null)
              KeyValueRow('Payment ID', p.gatewayPaymentId),
            const SizedBox(height: 14),
            AppButton('Share receipt',
                onPressed: () => SharePlus.instance.share(ShareParams(
                    text: p.receiptText(workspace),
                    subject: 'Converse360 receipt ${p.receiptNumber}'))),
          ]),
    );
  }
}
