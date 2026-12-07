import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models_more.dart';
import '../../core/theme.dart';
import '../../state/data_c2.dart';
import '../../state/data_more.dart';
import '../../state/data_tools.dart';
import '../../ui/c2.dart';
import '../../ui/widgets.dart';

// Campaign Manager workspace (handoff section 6). A campaign here IS a
// broadcast: the same rows, the same send pipeline as the web dashboard.
// Numbers are the provider-reported counters on `broadcasts`; nothing is
// inferred that Meta did not return.

class _Totals {
  _Totals(List<Broadcast> list)
      : count = list.length,
        scheduled = list
            .where((b) => const {'scheduled', 'queued', 'sending'}.contains(b.status))
            .length,
        recipients = list.fold(0, (a, b) => a + b.total),
        sent = list.fold(0, (a, b) => a + b.sent),
        delivered = list.fold(0, (a, b) => a + b.delivered),
        read = list.fold(0, (a, b) => a + b.read),
        replied = list.fold(0, (a, b) => a + b.replied),
        failed = list.fold(0, (a, b) => a + b.failed);
  final int count, scheduled, recipients, sent, delivered, read, replied, failed;
  String pct(int part, int of) =>
      of == 0 ? '—' : '${(part * 1000 / of).round() / 10}%';
}

class CampaignList extends StatelessWidget {
  const CampaignList(this.items, {super.key});
  final List<Broadcast> items;
  @override
  Widget build(BuildContext context) => MenuGroup([
        for (final b in items)
          MenuRow(
            icon: Icons.campaign_outlined,
            title: b.name,
            subtitle:
                '${fmtInt(b.total)} recipients · ${b.templateName} · ${fmtDate(b.scheduledAt ?? b.createdAt)}',
            trailing: StatusChip(b.status),
            onTap: () => showCampaignReport(context, b),
          ),
      ]);
}

/// C04-style report for one broadcast: the funnel, each stage as reported.
Future<void> showCampaignReport(BuildContext context, Broadcast b) {
  String pct(int n) => b.total == 0 ? '' : ' · ${(n * 100 / b.total).round()}%';
  return showAppSheet<void>(
    context,
    builder: (_) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(
          child: Text(b.name,
              style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800)),
        ),
        StatusChip(b.status),
      ]),
      Text('Template ${b.templateName} · ${fmtDate(b.scheduledAt ?? b.createdAt)}',
          style: const TextStyle(color: C.muted, fontSize: 12.5)),
      const SizedBox(height: 14),
      SoftCard(
        child: Bars(
          [b.total, b.sent, b.delivered, b.read, b.replied],
          const ['Target', 'Sent', 'Delivered', 'Read', 'Replied'],
        ),
      ),
      const SizedBox(height: 10),
      KeyValueRow('Recipients', fmtInt(b.total)),
      KeyValueRow('Accepted by WhatsApp', '${fmtInt(b.sent)}${pct(b.sent)}'),
      KeyValueRow('Delivered', '${fmtInt(b.delivered)}${pct(b.delivered)}'),
      KeyValueRow('Read', '${fmtInt(b.read)}${pct(b.read)}'),
      KeyValueRow('Replied', '${fmtInt(b.replied)}${pct(b.replied)}'),
      KeyValueRow('Failed', '${fmtInt(b.failed)}${pct(b.failed)}'),
      const SizedBox(height: 8),
      const Callout(
          'Read counts only include people whose WhatsApp shares read receipts.'),
    ]),
  );
}

// ---- Audience ------------------------------------------------------------------

class AudienceScreen extends ConsumerWidget {
  const AudienceScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stats = ref.watch(audienceStatsProvider);
    final segments = ref.watch(segmentsProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Audience')),
      body: TabPage(
        onRefresh: () async {
          ref.invalidate(audienceStatsProvider);
          ref.invalidate(segmentsProvider);
          await ref.read(audienceStatsProvider.future);
        },
        children: [
          AsyncSection(
            stats,
            onRetry: () => ref.invalidate(audienceStatsProvider),
            data: (s) => HeroCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Audience database',
                    style: TextStyle(color: C.muted, fontSize: 12)),
                Headline(fmtInt(s.total)),
                const Text(
                    'Contacts in this workspace. Eligibility is re-checked when a campaign sends.',
                    style: TextStyle(color: C.muted, fontSize: 12)),
                const SizedBox(height: 12),
                KpiGrid([
                  Kpi(fmtInt(s.reachable), 'Can receive marketing'),
                  Kpi(fmtInt(s.optedOut), 'Opted out'),
                ]),
              ]),
            ),
          ),
          const SectionLabel('Segments'),
          AsyncSection<List<ToolRow>>(
            segments,
            onRetry: () => ref.invalidate(segmentsProvider),
            data: (rows) => rows.isEmpty
                ? const EmptyState('No segments yet',
                    hint: 'Create named audiences on the web or from contacts.')
                : MenuGroup([
                    for (final r in rows)
                      MenuRow(
                        icon: Icons.groups_2_outlined,
                        title: r.title,
                        subtitle: r.subtitle,
                        trailing: r.badge == null ? null : Pill(r.badge!),
                      ),
                  ]),
          ),
          const SizedBox(height: 14),
          const Callout(
              'People who opted out are removed from every broadcast automatically, '
              'whatever audience you pick.'),
        ],
      ),
    );
  }
}

// ---- Reports -------------------------------------------------------------------

class ReportsScreen extends ConsumerWidget {
  const ReportsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(broadcastsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Campaign reports')),
      body: TabPage(
        onRefresh: () => ref.refresh(broadcastsProvider.future),
        children: [
          AsyncSection(
            list,
            onRetry: () => ref.invalidate(broadcastsProvider),
            data: (l) {
              final t = _Totals(l);
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                KpiGrid([
                  Kpi(fmtInt(t.recipients), 'Recipients'),
                  Kpi(fmtInt(t.delivered), 'Delivered',
                      hint: '${t.pct(t.delivered, t.sent)} of accepted'),
                  Kpi(fmtInt(t.replied), 'Replies',
                      hint: '${t.pct(t.replied, t.delivered)} of delivered'),
                  Kpi(fmtInt(t.failed), 'Failed'),
                ]),
                const SectionLabel('Funnel, all campaigns'),
                SoftCard(
                  child: Bars(
                    [t.recipients, t.sent, t.delivered, t.read, t.replied],
                    const ['Target', 'Sent', 'Delivered', 'Read', 'Replied'],
                  ),
                ),
                const SectionLabel('Campaigns',
                    trailing: Text('Tap to inspect',
                        style: TextStyle(color: C.muted, fontSize: 12))),
                l.isEmpty
                    ? const EmptyState('No campaigns yet')
                    : CampaignList(l),
              ]);
            },
          ),
        ],
      ),
    );
  }
}

// ---- Send queue ("approvals") ---------------------------------------------------

/// The prototype's approval queue. This backend has no approval step: a
/// created broadcast goes straight to the send queue. So this lists what is
/// waiting to go out, and says plainly that nothing awaits sign-off.
class ApprovalsScreen extends ConsumerWidget {
  const ApprovalsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(broadcastsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Send queue')),
      body: TabPage(
        onRefresh: () => ref.refresh(broadcastsProvider.future),
        children: [
          AsyncSection(
            list,
            onRetry: () => ref.invalidate(broadcastsProvider),
            data: (l) {
              final pending = l
                  .where((b) => const {'draft', 'scheduled', 'queued', 'sending'}
                      .contains(b.status))
                  .toList();
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                SectionLabel('Waiting to send',
                    trailing: Text('${pending.length}',
                        style: const TextStyle(color: C.muted, fontSize: 12))),
                pending.isEmpty
                    ? const EmptyState('Nothing is waiting to send')
                    : CampaignList(pending),
                const SizedBox(height: 14),
                const Callout(
                    'Broadcasts are sent without a separate approval step today. '
                    'A sign-off workflow with spend caps is planned for a later '
                    'release.'),
              ]);
            },
          ),
        ],
      ),
    );
  }
}
