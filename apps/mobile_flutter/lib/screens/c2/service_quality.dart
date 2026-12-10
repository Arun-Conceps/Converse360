import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme.dart';
import '../../state/data_ops.dart';
import '../../ui/c2.dart';
import '../../ui/widgets.dart';

/// Response time + CSAT for a window (M01/M03/A03). Both are computed by the
/// API from stored messages and ratings; each states its definition.
class ServiceQualitySection extends ConsumerWidget {
  const ServiceQualitySection(this.days, {super.key, this.showAgents = true});
  final int days;
  final bool showAgents;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rt = ref.watch(responseTimesProvider(days));
    // CSAT is sparse, so it always looks back at least 30 days.
    final csatDays = days < 30 ? 30 : days;
    final cs = ref.watch(csatProvider(csatDays));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionLabel('Service quality'),
      AsyncSection(
        rt,
        onRetry: () => ref.invalidate(responseTimesProvider(days)),
        data: (r) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          KpiGrid([
            Kpi(fmtMinutes(r.medianMinutes), 'Median first response',
                icon: Icons.timer_outlined),
            Kpi(r.withinTargetPct == null ? kNoValue : '${r.withinTargetPct}%',
                'Answered within ${r.targetMinutes} min',
                icon: Icons.speed),
            // QA-13: this counts customer turns STARTED in the period that
            // got no reply — closed chats included — which is not Home's
            // "waiting right now". Say which one it is.
            Kpi(fmtInt(r.waiting), 'Unanswered in this period',
                icon: Icons.hourglass_bottom,
                hint: r.waiting > 0 ? 'Includes closed chats' : null),
            cs.when(
              data: (c) => Kpi(c.csatPct == null ? kNoValue : '${c.csatPct}%',
                  'CSAT · ${fmtInt(c.rated)} rating${c.rated == 1 ? '' : 's'} (${c.days} d)',
                  icon: Icons.sentiment_satisfied_alt),
              loading: () => const Kpi(null, 'CSAT', icon: Icons.sentiment_satisfied_alt),
              error: (_, _) => const Kpi(kNoValue, 'CSAT unavailable',
                  icon: Icons.sentiment_satisfied_alt),
            ),
          ]),
          if (showAgents && r.byAgent.isNotEmpty) ...[
            const SectionLabel('Response time by teammate'),
            MenuGroup([
              for (final a in r.byAgent.take(10))
                MenuRow(
                  icon: Icons.person,
                  leading: AppAvatar(a.name),
                  title: a.name,
                  subtitle: '${fmtInt(a.replies)} first replies'
                      '${_csatOf(cs.value, a.userId)}',
                  trailing: Text(fmtMinutes(a.medianMinutes),
                      style: const TextStyle(
                          fontWeight: FontWeight.w800, fontSize: 15)),
                ),
            ]),
          ],
          if (r.byBot > 0)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('${fmtInt(r.byBot)} of ${fmtInt(r.answered)} turns were answered first by the AI agent.',
                  style: TextStyle(color: C.muted, fontSize: 12)),
            ),
          const SizedBox(height: 10),
          Callout(r.definition),
          if (cs.value != null) ...[
            const SizedBox(height: 8),
            Callout(cs.value!.definition, icon: Icons.sentiment_satisfied_alt),
          ],
        ]),
      ),
    ]);
  }

  static String _csatOf(CsatSummary? c, String userId) {
    if (c == null) return '';
    for (final a in c.byAgent) {
      if (a.userId == userId && a.csatPct != null) {
        return ' · CSAT ${a.csatPct}%';
      }
    }
    return '';
  }
}

int periodDays(String label) => switch (label) {
      'Today' => 1,
      '30 days' => 30,
      _ => 7,
    };
