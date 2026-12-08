import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/models_more.dart';
import '../core/theme.dart';
import '../state/auth.dart';
import '../state/data.dart';
import '../state/data_c2.dart';
import '../state/data_more.dart';
import '../state/data_ops.dart';
import '../ui/c2.dart';
import '../ui/widgets.dart';
import 'c2/tasks_screen.dart';

// Extra Home dashboard sections. Live figures only; each card opens the page
// that explains it.

/// Everything the dashboard sections read, so pull-to-refresh renews them.
void refreshHomeInsights(WidgetRef ref) {
  ref.invalidate(analyticsProvider(Period.week));
  ref.invalidate(broadcastsProvider);
  ref.invalidate(teamProvider);
  ref.invalidate(creditsProvider);
  ref.invalidate(whatsappHealthProvider);
  ref.invalidate(responseTimesProvider(7));
  ref.invalidate(csatProvider(30));
  ref.invalidate(pendingApprovalsProvider);
}

/// Follow-ups: what needs THIS person's reply, and how urgently.
class HomeFollowUps extends ConsumerWidget {
  const HomeFollowUps({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(authProvider).userId;
    final convs = ref.watch(conversationsProvider).value ?? const [];
    final now = DateTime.now();
    final mine =
        convs.where((c) => c.assignedAgentId == me && !c.isClosed).toList();
    final waiting = mine.where(awaitingReply).toList();
    final closing = waiting.where((c) {
      final l = windowLeft(c, now);
      return l != null && l.inHours < 4;
    }).length;

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: () => context.push('/tasks'),
          child: Ink(
            decoration: cardDecoration(radius: 18),
            padding: const EdgeInsets.all(14),
            child: Row(spacing: 12, children: [
              IconTile(closing > 0 ? Icons.timer_outlined : Icons.task_alt,
                  filled: closing > 0),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(
                      waiting.isEmpty
                          ? 'No follow-ups due'
                          : '${waiting.length} ${waiting.length == 1 ? 'chat' : 'chats'} waiting on your reply',
                      style: const TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w700),
                    ),
                    Text(
                      closing > 0
                          ? '$closing ${closing == 1 ? 'closes' : 'close'} its 24h reply window within 4 hours'
                          : 'My tasks: follow-ups from your assigned chats',
                      style: TextStyle(
                          fontSize: 12.5,
                          color: closing > 0 ? C.warn : C.muted,
                          fontWeight:
                              closing > 0 ? FontWeight.w600 : FontWeight.w400),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, color: C.muted),
            ]),
          ),
        ),
      ),
    );
  }
}

/// This week, business snapshot (admins), latest campaign and shortcuts.
class HomeInsights extends ConsumerWidget {
  const HomeInsights({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final role = ref.watch(authProvider).workspace?.role;
    final admin = isAdminRole(role);
    final week = ref.watch(analyticsProvider(Period.week));
    final broadcasts = ref.watch(broadcastsProvider).value ?? const [];

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionLabel('This week',
          trailing: TextButton(
              onPressed: () => context.push('/analytics'),
              child: const Text('Analytics'))),
      AsyncSection(
        week,
        onRetry: () => ref.invalidate(analyticsProvider(Period.week)),
        data: (s) => SoftCard(
          child: Column(children: [
            Row(children: [
              _Figure(fmtInt(s.conversations), 'Conversations'),
              _Figure(fmtInt(s.newContacts), 'New contacts'),
              _Figure(fmtInt(s.closed), 'Closed'),
            ]),
            const SizedBox(height: 14),
            Bars([for (final b in s.trend) b.value],
                [for (final b in s.trend) b.label],
                height: 110),
          ]),
        ),
      ),
      const _ServiceCard(),
      if (admin) const _ApprovalsBanner(),
      if (admin) ...[
        const SectionLabel('Business'),
        const _BusinessGrid(),
      ],
      if (broadcasts.isNotEmpty) ...[
        SectionLabel('Latest campaign',
            trailing: TextButton(
                onPressed: () => context.push('/reports'),
                child: const Text('All reports'))),
        _CampaignCard(broadcasts.first),
      ],
      const SectionLabel('Shortcuts'),
      QuickActions([
        QuickAction('New broadcast',
            icon: Icons.campaign_outlined,
            onTap: () => context.push('/broadcasts/new')),
        QuickAction('Deals',
            icon: Icons.view_kanban_outlined,
            onTap: () => context.push('/deals')),
        if (admin)
          QuickAction('Approvals',
              icon: Icons.verified_user_outlined,
              onTap: () => context.push('/approvals')),
        if (admin)
          QuickAction('Invite teammate',
              icon: Icons.person_add_alt_1,
              onTap: () => context.push('/team')),
        QuickAction('Quick replies',
            icon: Icons.bolt_outlined,
            onTap: () => context.push('/quick-replies')),
        if (!admin)
          QuickAction('Expert support',
              icon: Icons.support_agent,
              onTap: () => context.push('/support')),
      ]),
    ]);
  }
}

class _Figure extends StatelessWidget {
  const _Figure(this.value, this.label);
  final String value, label;
  @override
  Widget build(BuildContext context) => Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(value,
              style:
                  const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
          Text(label, style: const TextStyle(fontSize: 12, color: C.muted)),
        ]),
      );
}

class _BusinessGrid extends ConsumerWidget {
  const _BusinessGrid();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final team = ref.watch(teamProvider);
    final credits = ref.watch(creditsProvider);
    final wa = ref.watch(whatsappHealthProvider);
    final plan = ref.watch(authProvider).workspace?.planName;
    return KpiGrid([
      Kpi(team.hasError ? '—' : team.value?.length.toString(), 'Team members',
          icon: Icons.groups_outlined, onTap: () => context.push('/team')),
      Kpi(
          credits.hasError
              ? '—'
              : credits.value == null
                  ? null
                  : credits.value!.ownKey
                      ? 'Own key'
                      : fmtInt(credits.value!.balance),
          'AI credits',
          icon: Icons.auto_awesome,
          hint: credits.value?.low == true && credits.value?.ownKey == false
              ? 'Running low'
              : null,
          onTap: () => context.push('/credits')),
      Kpi(
          wa.hasError
              ? 'Unknown'
              : wa.value == null
                  ? null
                  : (wa.value!.connected ? 'Connected' : 'Attention'),
          'WhatsApp',
          icon: Icons.monitor_heart_outlined,
          hint: wa.value?.connected == false ? 'Tap to see why' : null,
          onTap: () => context.push('/health')),
      Kpi(plan ?? 'No plan', 'Plan',
          icon: Icons.credit_card_outlined,
          onTap: () => context.push('/plan')),
    ]);
  }
}

class _CampaignCard extends StatelessWidget {
  const _CampaignCard(this.b);
  final Broadcast b;
  @override
  Widget build(BuildContext context) {
    String pct(int n, int of) => of == 0 ? '—' : '${(n * 100 / of).round()}%';
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () => context.push('/reports'),
        child: Ink(
          decoration: cardDecoration(radius: 18),
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(spacing: 10, children: [
              const IconTile(Icons.campaign_outlined, size: 38),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(b.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w700)),
                      Text('${fmtInt(b.total)} recipients',
                          style:
                              const TextStyle(fontSize: 12, color: C.muted)),
                    ]),
              ),
              StatusChip(b.status),
            ]),
            const SizedBox(height: 12),
            Row(children: [
              _Figure(pct(b.delivered, b.sent), 'Delivered'),
              _Figure(pct(b.read, b.delivered), 'Read'),
              _Figure(fmtInt(b.replied), 'Replies'),
            ]),
          ]),
        ),
      ),
    );
  }
}


/// Response time and CSAT at a glance (handoff M01: "response SLA").
class _ServiceCard extends ConsumerWidget {
  const _ServiceCard();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rt = ref.watch(responseTimesProvider(7));
    final cs = ref.watch(csatProvider(30)).value;
    final r = rt.value;
    if (rt.hasError) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: () => context.push('/analytics'),
          child: SoftCard(
            child: Row(children: [
              _Figure(r == null ? '…' : fmtMinutes(r.medianMinutes), 'Median reply'),
              _Figure(
                  r?.withinTargetPct == null ? '—' : '${r!.withinTargetPct}%',
                  'Within ${r?.targetMinutes ?? 15} min'),
              _Figure(cs?.csatPct == null ? '—' : '${cs!.csatPct}%', 'CSAT'),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Shown only when a campaign is waiting for this admin's decision.
class _ApprovalsBanner extends ConsumerWidget {
  const _ApprovalsBanner();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final n = ref.watch(pendingApprovalsProvider).value?.length ?? 0;
    if (n == 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: MenuGroup([
        MenuRow(
          icon: Icons.verified_user_outlined,
          title: '$n campaign${n == 1 ? '' : 's'} waiting for approval',
          subtitle: 'Review before it goes out',
          onTap: () => context.push('/approvals'),
        ),
      ]),
    );
  }
}
