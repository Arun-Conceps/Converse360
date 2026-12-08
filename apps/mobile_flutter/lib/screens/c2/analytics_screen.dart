import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme.dart';
import '../../state/data_c2.dart';
import '../../state/data_ops.dart';
import '../../ui/c2.dart';
import '../../ui/widgets.dart';
import 'service_quality.dart';
import '../../ui/notification_bell.dart';

const _channelNames = {
  'whatsapp': 'WhatsApp',
  'instagram': 'Instagram',
  'web': 'Website chat',
};

/// M03 analytics. Each figure states what it counts; nothing is estimated.
class AnalyticsScreen extends ConsumerStatefulWidget {
  const AnalyticsScreen({super.key});
  @override
  ConsumerState<AnalyticsScreen> createState() => _AnalyticsScreenState();
}

class _AnalyticsScreenState extends ConsumerState<AnalyticsScreen> {
  Period period = Period.week;

  @override
  Widget build(BuildContext context) {
    final stats = ref.watch(analyticsProvider(period));
    final team = ref.watch(teamProvider).value ?? const [];
    final names = {for (final m in team) m.userId: m.name};

    return Scaffold(
      appBar: AppBar(title: const Text('Analytics'),
        actions: bellActions,
      ),
      body: TabPage(
        onRefresh: () {
          final d = periodDays(period.label);
          ref.invalidate(responseTimesProvider(d));
          ref.invalidate(csatProvider(d < 30 ? 30 : d));
          return ref.refresh(analyticsProvider(period).future);
        },
        children: [
          Wrap(spacing: 8, children: [
            for (final p in Period.values)
              ChoiceChip(
                label: Text(p.label),
                selected: p == period,
                showCheckmark: false,
                selectedColor: const Color(0xFF183528),
                labelStyle: TextStyle(
                    color: p == period ? Colors.white : C.fg,
                    fontWeight: FontWeight.w600),
                onSelected: (_) => setState(() => period = p),
              ),
          ]),
          const SizedBox(height: 12),
          AsyncSection(
            stats,
            onRetry: () => ref.invalidate(analyticsProvider(period)),
            data: (s) {
              final channelTotal =
                  s.byChannel.values.fold<int>(0, (a, b) => a + b);
              final agents = s.byAgent.entries.toList()
                ..sort((a, b) => b.value.compareTo(a.value));
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                KpiGrid([
                  Kpi(fmtInt(s.conversations), 'Conversations started'),
                  Kpi(fmtInt(s.newContacts), 'New contacts'),
                  Kpi(fmtInt(s.closed), 'Of those, closed'),
                  Kpi(fmtInt(s.openNow), 'Open right now'),
                ]),
                SectionLabel('Conversation trend',
                    trailing: Text(period.label,
                        style: const TextStyle(color: C.muted, fontSize: 12))),
                SoftCard(
                  child: Bars([for (final b in s.trend) b.value],
                      [for (final b in s.trend) b.label]),
                ),
                const SectionLabel('Channel split'),
                SoftCard(
                  padding: 14,
                  child: channelTotal == 0
                      ? const Text('No conversations in this period.',
                          style: TextStyle(color: C.muted))
                      : Column(children: [
                          for (final e in s.byChannel.entries)
                            KeyValueRow(_channelNames[e.key] ?? e.key,
                                '${(e.value * 100 / channelTotal).round()}%  ·  ${fmtInt(e.value)}'),
                        ]),
                ),
                const SectionLabel('Agent productivity'),
                agents.isEmpty
                    ? const SoftCard(
                        child: Text('No assigned conversations in this period.',
                            style: TextStyle(color: C.muted)))
                    : MenuGroup([
                        for (final e in agents.take(10))
                          MenuRow(
                            icon: Icons.person,
                            leading: AppAvatar(names[e.key] ?? 'Former teammate'),
                            title: names[e.key] ?? 'Former teammate',
                            subtitle: 'Assigned conversations started in period',
                            trailing: Text(fmtInt(e.value),
                                style: const TextStyle(
                                    fontWeight: FontWeight.w800, fontSize: 16)),
                          ),
                      ]),
                ServiceQualitySection(periodDays(period.label)),
                const SizedBox(height: 14),
                const Callout(
                    'Volume figures count conversations started in the selected '
                    'period.'),
              ]);
            },
          ),
        ],
      ),
    );
  }
}
