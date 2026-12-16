import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/inbox_logic.dart';
import '../core/models_more.dart';
import '../core/theme.dart';
import '../state/access.dart';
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
  ref.invalidate(analyticsProvider(Period.week.span()));
  ref.invalidate(broadcastsProvider);
  ref.invalidate(teamProvider);
  ref.invalidate(creditsProvider);
  ref.invalidate(whatsappHealthProvider);
  ref.invalidate(responseTimesProvider(7));
  ref.invalidate(csatProvider(30));
  ref.invalidate(pendingApprovalsProvider);
  ref.invalidate(audienceStatsProvider);
  ref.invalidate(accessProvider);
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
                          fontSize: 15, fontWeight: FontWeight.w600),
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
              Icon(Icons.chevron_right, color: C.muted),
            ]),
          ),
        ),
      ),
    );
  }
}

/// The rest of Home, by role view (handoff M01 / A01 / C01).
class HomeInsights extends ConsumerWidget {
  const HomeInsights({super.key, required this.view});
  final RoleView view;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final access = currentAccess(ref);
    final broadcasts = ref.watch(broadcastsProvider).value ?? const [];
    final latest = broadcasts.isEmpty ? null : broadcasts.first;

    Widget latestCampaign() => latest == null
        ? const SizedBox.shrink()
        : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SectionLabel('Latest campaign',
                trailing: TextButton(
                    onPressed: () => context.push('/reports'),
                    child: const Text('All reports'))),
            _CampaignCard(latest),
          ]);

    return switch (view) {
      // M01 — business dashboard: status, health, actionable alerts,
      // shortcuts to invite, top up, approvals, billing, support, analytics.
      RoleView.management => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (access.approveCampaigns) const _ApprovalsBanner(),
            const SectionLabel('Business'),
            const _BusinessGrid(),
            const _ServiceCard(),
            const _ThisWeek(),
            const _CampaignKpis(),
            latestCampaign(),
            const SectionLabel('Shortcuts'),
            QuickActions([
              QuickAction('Invite agent',
                  icon: Icons.person_add_alt_1,
                  onTap: () => context.push('/team')),
              QuickAction('Top up credits',
                  icon: Icons.bolt_outlined,
                  onTap: () => context.push('/credits')),
              QuickAction('Approvals',
                  icon: Icons.verified_user_outlined,
                  onTap: () => context.push('/approvals')),
              QuickAction('Billing',
                  icon: Icons.credit_card_outlined,
                  onTap: () => context.push('/plan')),
              QuickAction('Analytics',
                  icon: Icons.bar_chart_rounded,
                  onTap: () => context.push('/analytics')),
              QuickAction('Account health',
                  icon: Icons.monitor_heart_outlined,
                  onTap: () => context.push('/health')),
              // Eighth tile: an even 4 x 2 grid. Management always has
              // Contacts (More gates it on this same view).
              QuickAction('Contacts',
                  icon: Icons.people_outline,
                  onTap: () => context.go('/contacts')),
              QuickAction('Expert support',
                  icon: Icons.support_agent,
                  onTap: () => context.push('/support')),
            ]),
          ],
        ),
      // A01 — the agent's day: their own pace and the inbox.
      RoleView.agent => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _ServiceCard(),
            const SectionLabel('Shortcuts'),
            QuickActions([
              QuickAction('My tasks',
                  icon: Icons.task_alt, onTap: () => context.go('/a/tasks')),
              QuickAction('Quick replies',
                  icon: Icons.bolt_outlined,
                  onTap: () => context.push('/quick-replies')),
              QuickAction('Deals',
                  icon: Icons.view_kanban_outlined,
                  onTap: () => context.push('/deals')),
              QuickAction('Expert support',
                  icon: Icons.support_agent,
                  onTap: () => context.push('/support')),
            ]),
          ],
        ),
      // C01 — campaign execution and performance.
      RoleView.campaign => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (access.approveCampaigns) const _ApprovalsBanner(),
            const _CampaignKpis(),
            latestCampaign(),
            const SectionLabel('Shortcuts'),
            QuickActions([
              if (access.createCampaigns)
                QuickAction('New campaign',
                    icon: Icons.add_circle_outline,
                    onTap: () => context.push('/broadcasts/new')),
              QuickAction('Approvals',
                  icon: Icons.verified_user_outlined,
                  onTap: () => context.push('/approvals')),
              QuickAction('Audience',
                  icon: Icons.groups_2_outlined,
                  onTap: () => context.go('/c/audience')),
              QuickAction('Reports',
                  icon: Icons.insights_outlined,
                  onTap: () => context.go('/c/reports')),
              QuickAction('Expert support',
                  icon: Icons.support_agent,
                  onTap: () => context.push('/support')),
            ]),
          ],
        ),
    };
  }
}

class _ThisWeek extends ConsumerWidget {
  const _ThisWeek();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final week = ref.watch(analyticsProvider(Period.week.span()));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionLabel('This week',
          trailing: TextButton(
              onPressed: () => context.go('/m/analytics'),
              child: const Text('Analytics'))),
      AsyncSection(
        week,
        onRetry: () => ref.invalidate(analyticsProvider(Period.week.span())),
        data: (s) => SoftCard(
          child: Column(children: [
            Row(children: [
              _Figure(fmtInt(s.conversations), 'Conversations'),
              _Figure(fmtInt(s.newContacts), 'New leads'),
              _Figure(fmtInt(s.openNow), 'Open now'),
            ]),
            const SizedBox(height: 14),
            Bars([for (final b in s.trend) b.value],
                [for (final b in s.trend) b.label],
                height: 110),
          ]),
        ),
      ),
    ]);
  }
}

/// Campaign totals across every campaign, plus reachable audience.
class _CampaignKpis extends ConsumerWidget {
  const _CampaignKpis();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(broadcastsProvider).value ?? const <Broadcast>[];
    final aud = ref.watch(audienceStatsProvider).value;
    final pending = ref.watch(pendingApprovalsProvider).value?.length;
    final live = list
        .where((b) => const {'scheduled', 'queued', 'sending'}.contains(b.status))
        .length;
    final sent = list.fold<int>(0, (a, b) => a + b.sent);
    final delivered = list.fold<int>(0, (a, b) => a + b.delivered);
    final read = list.fold<int>(0, (a, b) => a + b.read);
    String pct(int part, int of) => of == 0 ? '0%' : '${(part * 100 / of).round()}%';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionLabel('Campaigns'),
      KpiGrid([
        Kpi(fmtInt(live), 'Scheduled or sending',
            icon: Icons.schedule, onTap: () => context.push('/approvals')),
        Kpi(pending == null ? null : fmtInt(pending), 'Waiting for approval',
            icon: Icons.verified_user_outlined,
            onTap: () => context.push('/approvals')),
        Kpi(pct(delivered, sent), 'Delivered (of sent)',
            icon: Icons.done_all, onTap: () => context.go('/c/reports')),
        Kpi(pct(read, sent), 'Read (where reported)',
            icon: Icons.visibility_outlined,
            onTap: () => context.go('/c/reports')),
        Kpi(aud == null ? null : fmtInt(aud.reachable), 'Reachable contacts',
            icon: Icons.groups_2_outlined,
            onTap: () => context.go('/c/audience')),
        Kpi(aud == null ? null : fmtInt(aud.optedOut), 'Opted out',
            icon: Icons.block, onTap: () => context.go('/c/audience')),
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
                  const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
          Text(label, style: TextStyle(fontSize: 12, color: C.muted)),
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
      Kpi(team.hasError ? kNoValue : team.value?.length.toString(), 'Team members',
          icon: Icons.groups_outlined, onTap: () => context.push('/team')),
      Kpi(
          credits.hasError
              ? kNoValue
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
    String pct(int n, int of) => of == 0 ? '0%' : '${(n * 100 / of).round()}%';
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
                              fontSize: 15, fontWeight: FontWeight.w600)),
                      Text('${fmtInt(b.total)} recipients',
                          style:
                              TextStyle(fontSize: 12, color: C.muted)),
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
            // Never "N/A" on Home: a rate with nothing to measure yet is
            // replaced by the COUNT behind it (replies, unanswered,
            // ratings), which is a true number even when it is 0.
            child: Row(children: [
              if (r == null) ...[
                const _Figure('…', 'Median reply'),
                const _Figure('…', 'Within target'),
              ] else ...[
                r.medianMinutes == null
                    ? _Figure(fmtInt(r.answered), 'Replies · ${r.days}d')
                    : _Figure(fmtMinutes(r.medianMinutes), 'Median reply'),
                r.withinTargetPct == null
                    ? _Figure(fmtInt(r.waiting), 'Unanswered · ${r.days}d')
                    : _Figure('${r.withinTargetPct}%',
                        'Within ${r.targetMinutes} min'),
              ],
              cs == null
                  ? const _Figure('…', 'CSAT')
                  : cs.csatPct == null
                      ? _Figure(fmtInt(cs.rated), 'Ratings · ${cs.days}d')
                      : _Figure('${cs.csatPct}%', 'CSAT'),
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
