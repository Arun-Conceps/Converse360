import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config.dart';
import '../../core/theme.dart';
import '../../state/auth.dart';
import '../../state/data_c2.dart';
import '../../ui/c2.dart';
import '../../ui/widgets.dart';
import '../../ui/notification_bell.dart';

void openWeb(String path) => launchUrl(Uri.parse('${Config.webUrl}$path'),
    mode: LaunchMode.externalApplication);

String _statusLabel(String? s) => switch (s) {
      'active' => 'Active',
      'trial' || 'trialing' => 'Trial',
      'past_due' => 'Payment late',
      'expired' => 'Expired',
      'cancelled' => 'Cancelled',
      null => 'No plan',
      _ => s,
    };

PillTone _statusTone(String? s) => switch (s) {
      'active' || 'trial' || 'trialing' => PillTone.ok,
      'past_due' => PillTone.warn,
      _ => PillTone.bad,
    };

/// M04 subscription and AI credits. Money moves only through server-confirmed
/// checkout (Razorpay on the web); the phone shows the state and hands off.
class PlanScreen extends ConsumerWidget {
  const PlanScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final plan = ref.watch(planInfoProvider);
    final credits = ref.watch(creditsProvider);
    final team = ref.watch(teamProvider).value;
    final isOwnerRole = ref.watch(authProvider).workspace?.role == 'owner';

    Future<void> refresh() async {
      ref.invalidate(planInfoProvider);
      ref.invalidate(creditsProvider);
      await ref.read(planInfoProvider.future);
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Plan & billing'),
        actions: bellActions,
      ),
      body: TabPage(onRefresh: refresh, children: [
        AsyncSection(
          plan,
          onRetry: () => ref.invalidate(planInfoProvider),
          data: (p) => HeroCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Current subscription',
                  style: TextStyle(color: C.muted, fontSize: 12)),
              Headline(p.displayName ?? 'No plan yet'),
              const SizedBox(height: 12),
              Row(children: [
                Pill(_statusLabel(p.status), tone: _statusTone(p.status)),
                const Spacer(),
                if ((p.status == 'trial' || p.status == 'trialing') &&
                    p.trialEndsAt != null)
                  Text('Trial ends ${fmtDate(p.trialEndsAt)}',
                      style: TextStyle(color: C.muted, fontSize: 12)),
              ]),
              const Divider(height: 26),
              Text(
                [
                  if (team != null)
                    p.seatLimit == null
                        ? '${team.length} members'
                        : '${team.length}/${p.seatLimit} seats',
                  if (p.priceMonthly != null && p.priceMonthly! > 0)
                    '₹${fmtInt(p.priceMonthly!)}/month',
                ].join(' · '),
                style: TextStyle(color: C.muted, fontSize: 12),
              ),
              const SizedBox(height: 13),
              if (p.isOwner)
                QuickActions([
                  QuickAction('Compare / upgrade',
                      onTap: () => showPlansSheet(context, p)),
                  QuickAction('Pay or autopay',
                      onTap: () => context.push('/billing')),
                ])
              else
                Callout(
                    'Only the workspace owner${p.ownerName == null ? '' : ' (${p.ownerName})'} '
                    'can change or pay for the plan.'),
            ]),
          ),
        ),
        const SectionLabel('AI credit balance'),
        MenuGroup([
          MenuRow(
            icon: Icons.auto_awesome,
            title: credits.value == null
                ? 'AI credits'
                : credits.value!.ownKey
                    ? 'Using your own AI key'
                    : '${fmtInt(credits.value!.balance)} AI credits',
            subtitle: 'Top-ups, consumption and transactions',
            onTap: () => context.push('/credits'),
          ),
          if (isOwnerRole)
            MenuRow(
              icon: Icons.autorenew,
              title: 'Payment method',
              subtitle: 'Autopay or pay each period manually',
              onTap: () => context.push('/billing'),
            ),
          MenuRow(
            icon: Icons.receipt_long_outlined,
            title: 'Payment history',
            subtitle: 'Receipts for plan payments and AI credits',
            onTap: () => context.push('/billing/payments'),
          ),
          MenuRow(
            icon: Icons.open_in_new,
            title: 'Full billing on the web',
            subtitle: 'Opens Settings → Plan & billing',
            onTap: () => openWeb('/settings?tab=pricing'),
          ),
        ]),
        const SizedBox(height: 14),
        const Callout(
            'Payments are confirmed by the server before anything changes. '
            'Subscription and credit purchases happen in the web checkout.'),
      ]),
    );
  }
}

Future<void> showPlansSheet(BuildContext context, PlanInfo p) =>
    showAppSheet<void>(
      context,
      builder: (ctx) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Manage subscription',
            style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800)),
        const SizedBox(height: 12),
        for (final o in p.plans)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: SoftCard(
              padding: 12,
              child: Row(spacing: 12, children: [
                const IconTile(Icons.workspace_premium_outlined),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(o.displayName,
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text(
                        [
                          o.enquiryOnly
                              ? 'Custom pricing'
                              : '₹${fmtInt(o.priceMonthly)}/month',
                          o.maxTeamMembers == null
                              ? 'unlimited seats'
                              : '${o.maxTeamMembers} seats',
                        ].join(' · '),
                        style: TextStyle(color: C.muted, fontSize: 12)),
                  ]),
                ),
                if (o.name == p.planName)
                  const Pill('Current', tone: PillTone.ok)
                else
                  TextButton(
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      openWeb('/pricing');
                    },
                    child: Text(o.enquiryOnly ? 'Enquire' : 'Choose'),
                  ),
              ]),
            ),
          ),
        const Callout('Choosing a plan opens the secure web checkout.'),
      ]),
    );
