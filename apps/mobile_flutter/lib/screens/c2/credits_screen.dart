import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme.dart';
import '../../state/auth.dart';
import '../../state/data_c2.dart';
import '../../ui/c2.dart';
import '../../ui/widgets.dart';
import 'plan_screen.dart';

const _featureNames = {
  'auto_reply': 'Auto-replies',
  'draft': 'Reply drafts',
  'playground': 'Agent playground',
  'automation_draft': 'Automation builder',
  'flow_draft': 'Flow builder',
  'indexing': 'Knowledge indexing',
};

String _feature(String? f) =>
    _featureNames[f] ?? (f == null ? 'Other' : f.replaceAll('_', ' '));

/// AI credit wallet: balance, last 7 days of use, split by feature, and the
/// ledger. Every number comes from `ai_credit_ledger` through the API.
class CreditsScreen extends ConsumerWidget {
  const CreditsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final credits = ref.watch(creditsProvider);
    final ledger = ref.watch(ledgerProvider);
    final role = ref.watch(authProvider).workspace?.role;
    final admin = role == 'owner' || role == 'admin';

    return Scaffold(
      appBar: AppBar(title: const Text('AI credit wallet')),
      body: TabPage(
        onRefresh: () async {
          ref.invalidate(creditsProvider);
          ref.invalidate(ledgerProvider);
          await ref.read(creditsProvider.future);
        },
        children: [
          AsyncSection(
            credits,
            onRetry: () => ref.invalidate(creditsProvider),
            data: (c) => HeroCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(c.ownKey ? 'Credit mode' : 'Available AI credits',
                    style: TextStyle(color: C.muted, fontSize: 12)),
                Headline(c.ownKey ? 'Your own key' : fmtInt(c.balance), size: 40),
                Text(
                    c.ownKey
                        ? 'Your AI provider bills you directly; nothing is metered here.'
                        : creditBreakdown(c),
                    style: TextStyle(color: C.muted, fontSize: 12)),
                if (c.low && !c.ownKey) ...[
                  const SizedBox(height: 8),
                  const Pill('Running low', tone: PillTone.warn),
                ],
                const SizedBox(height: 14),
                if (admin && !c.ownKey)
                  QuickAction('Top up credits',
                      icon: Icons.add,
                      onTap: () => _showPacks(context, c)),
              ]),
            ),
          ),
          if (admin) ...[
            SectionLabel('AI credit usage',
                trailing: Text('Last 7 days',
                    style: TextStyle(color: C.muted, fontSize: 12))),
            AsyncSection(
              ledger,
              onRetry: () => ref.invalidate(ledgerProvider),
              data: (entries) {
                final now = DateTime.now();
                final start = DateTime(now.year, now.month, now.day)
                    .subtract(const Duration(days: 6));
                final days = [
                  for (var d = 0; d < 7; d++) start.add(Duration(days: d))
                ];
                final perDay = [
                  for (final d in days)
                    entries
                        .where((e) =>
                            e.delta < 0 &&
                            e.createdAt.toLocal().year == d.year &&
                            e.createdAt.toLocal().month == d.month &&
                            e.createdAt.toLocal().day == d.day)
                        .fold<int>(0, (a, e) => a - e.delta)
                ];
                const wd = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
                final split = <String, int>{};
                for (final e in entries.where((e) => e.delta < 0)) {
                  split[_feature(e.feature)] =
                      (split[_feature(e.feature)] ?? 0) - e.delta;
                }
                final used = split.values.fold<int>(0, (a, b) => a + b);
                return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  SoftCard(
                      child: Bars(perDay, [for (final d in days) wd[d.weekday - 1]])),
                  const SectionLabel('Consumption split'),
                  SoftCard(
                    padding: 14,
                    child: used == 0
                        ? Text('No credits used recently.',
                            style: TextStyle(color: C.muted))
                        : Column(children: [
                            for (final e in (split.entries.toList()
                              ..sort((a, b) => b.value.compareTo(a.value))))
                              KeyValueRow(e.key,
                                  '${(e.value * 100 / used).round()}%  ·  ${fmtInt(e.value)}'),
                          ]),
                  ),
                  const SectionLabel('Recent transactions'),
                  entries.isEmpty
                      ? EmptyState(credits.value == null ||
                              (credits.value!.lifetimePurchased == 0 &&
                                  credits.value!.lifetimeConsumed == 0)
                              ? 'No transactions yet'
                              // C2-03: totals without rows is a wallet whose
                              // history predates the ledger (or was set by
                              // support); say so instead of contradicting
                              // the figures above.
                              : 'No itemised transactions',
                          hint: credits.value == null ||
                                  (credits.value!.lifetimePurchased == 0 &&
                                      credits.value!.lifetimeConsumed == 0)
                              ? null
                              : 'The totals above include activity from before itemised history began.')
                      : MenuGroup([
                          for (final e in entries.take(15))
                            MenuRow(
                              icon: e.delta >= 0
                                  ? Icons.add_circle_outline
                                  : Icons.remove_circle_outline,
                              title: e.delta >= 0
                                  ? (e.reason == 'purchase'
                                      ? 'Top-up'
                                      : e.reason.replaceAll('_', ' '))
                                  : _feature(e.feature),
                              subtitle:
                                  '${fmtDate(e.createdAt)} · balance ${fmtInt(e.balanceAfter)}',
                              trailing: Text(
                                  '${e.delta > 0 ? '+' : ''}${fmtInt(e.delta)}',
                                  style: TextStyle(
                                      fontWeight: FontWeight.w800,
                                      color: e.delta >= 0 ? C.accent : C.fg)),
                            ),
                        ]),
                ]);
              },
            ),
          ] else
            const Padding(
              padding: EdgeInsets.only(top: 14),
              child: Callout(
                  'Spending history and top-ups are visible to Owners and Admins.'),
            ),
        ],
      ),
    );
  }

  void _showPacks(BuildContext context, Credits c) => showAppSheet<void>(
        context,
        builder: (ctx) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('AI credit top-up',
              style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text('Prices come from the server. Payment opens the secure web checkout.',
              style: TextStyle(color: C.muted, fontSize: 12.5)),
          const SizedBox(height: 12),
          if (c.packs.isEmpty)
            const EmptyState('No credit packs are on sale right now')
          else
            MenuGroup([
              for (final p in c.packs)
                MenuRow(
                  icon: Icons.auto_awesome,
                  title: '${fmtInt(p.credits)} credits',
                  subtitle:
                      '${fmtMoneyMinor(p.priceMinor, p.currency)}${p.badge == null ? '' : ' · ${p.badge}'}',
                  trailing: Icon(Icons.open_in_new, color: C.muted, size: 18),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    openWeb('/agents');
                  },
                ),
            ]),
        ]),
      );
}

/// The hero line must add up to the balance (C2-03). Purchases are not the
/// only credits in: every workspace starts with free credits, and support
/// can add some — neither counts as "bought", so the old
/// "2,500 bought · 910 used" sat under 1,840 and was 250 out.
String creditBreakdown(Credits c) {
  final other = c.balance - c.lifetimePurchased + c.lifetimeConsumed;
  final parts = <String>[
    '${fmtInt(c.lifetimePurchased)} bought',
    if (other > 0) '${fmtInt(other)} free or added by support',
    if (other < 0) '${fmtInt(-other)} removed by support',
    '${fmtInt(c.lifetimeConsumed)} used',
  ];
  return parts.join(' · ');
}
