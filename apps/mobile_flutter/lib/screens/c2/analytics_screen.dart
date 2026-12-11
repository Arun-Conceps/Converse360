import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/theme.dart';
import '../../state/auth.dart';
import '../../state/data_c2.dart';
import '../../state/data_more.dart' show membersProvider;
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
  const AnalyticsScreen({super.key, this.serviceQuality = false});

  /// QA-34: opened from More → Service quality, the screen carries that
  /// title and leads with response times and CSAT.
  final bool serviceQuality;
  @override
  ConsumerState<AnalyticsScreen> createState() => _AnalyticsScreenState();
}

class _AnalyticsScreenState extends ConsumerState<AnalyticsScreen> {
  Period? period = Period.week;
  DateSpan span = Period.week.span();

  /// The range as first and last day, for the service-quality calls.
  MetricsRange get _range =>
      (first: span.start, last: span.end.subtract(const Duration(days: 1)));

  Future<void> _pickCustom() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: now.subtract(const Duration(days: 365)),
      lastDate: now,
      initialDateRange: DateTimeRange(
        start: span.start,
        end: span.end.subtract(const Duration(days: 1)),
      ),
      helpText: 'Choose a date range',
      builder: dashSafePicker,
    );
    if (picked == null || !mounted) return;
    setState(() {
      period = null;
      span = DateSpan.inclusive(picked.start, picked.end);
    });
  }

  Future<void> _export(Analytics a, Map<String, String> names) async {
    final csv = analyticsCsv(a, names,
        rt: ref.read(responseTimesForRangeProvider(_range)).value,
        csat: ref.read(csatForRangeProvider(_range)).value);
    String d(DateTime t) =>
        '${t.year}${t.month.toString().padLeft(2, '0')}${t.day.toString().padLeft(2, '0')}';
    final file = XFile.fromData(
      utf8.encode(csv),
      mimeType: 'text/csv',
      name: 'converse360-analytics-${d(a.span.start)}.csv',
    );
    await SharePlus.instance.share(ShareParams(
      files: [file],
      fileNameOverrides: ['converse360-analytics-${d(a.span.start)}.csv'],
      subject: 'Converse360 analytics · ${a.span.label}',
    ));
  }

  @override
  Widget build(BuildContext context) {
    final stats = ref.watch(analyticsProvider(span));
    // M03: export only for workspace management.
    final canExport = isAdminRole(ref.watch(authProvider).workspace?.role);
    // QA-33: /account/members hides emails from non-admins, so a teammate
    // without a full name came back as "Teammate". The profile lookup
    // (membersProvider, scoped to this workspace) has the email; prefer a
    // real name from either.
    final team = ref.watch(teamProvider).value ?? const [];
    final people = ref.watch(membersProvider).value ?? const [];
    final names = <String, String>{
      for (final p in people) p.userId: p.displayName,
      for (final m in team)
        if (m.name != 'Teammate') m.userId: m.name,
    };

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.serviceQuality ? 'Service quality' : 'Analytics'),
        actions: [
          if (canExport && stats.hasValue)
            IconButton(
              tooltip: 'Export CSV',
              icon: const Icon(Icons.ios_share),
              onPressed: () => _export(stats.value!, names),
            ),
          ...bellActions,
        ],
      ),
      body: TabPage(
        onRefresh: () {
          ref.invalidate(responseTimesForRangeProvider(_range));
          ref.invalidate(csatForRangeProvider(_range));
          return ref.refresh(analyticsProvider(span).future);
        },
        children: [
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final p in Period.values)
              ChoiceChip(
                label: Text(p.label),
                selected: p == period,
                showCheckmark: false,
                selectedColor: const Color(0xFF183528),
                labelStyle: TextStyle(
                    color: p == period ? Colors.white : C.fg,
                    fontWeight: FontWeight.w600),
                onSelected: (_) => setState(() {
                  period = p;
                  span = p.span();
                }),
              ),
            ChoiceChip(
              avatar: Icon(Icons.date_range,
                  size: 16, color: period == null ? Colors.white : C.fg),
              label: Text(period == null ? span.label : 'Custom'),
              selected: period == null,
              showCheckmark: false,
              selectedColor: const Color(0xFF183528),
              labelStyle: TextStyle(
                  color: period == null ? Colors.white : C.fg,
                  fontWeight: FontWeight.w600),
              onSelected: (_) => _pickCustom(),
            ),
          ]),
          const SizedBox(height: 12),
          if (widget.serviceQuality) ServiceQualitySection(_range, span.label),
          AsyncSection(
            stats,
            onRetry: () => ref.invalidate(analyticsProvider(span)),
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
                    trailing: Text(span.label,
                        style: TextStyle(color: C.muted, fontSize: 12))),
                SoftCard(
                  child: Bars([for (final b in s.trend) b.value],
                      [for (final b in s.trend) b.label]),
                ),
                const SectionLabel('Channel split'),
                SoftCard(
                  padding: 14,
                  child: channelTotal == 0
                      ? Text('No conversations in this period.',
                          style: TextStyle(color: C.muted))
                      : Column(children: [
                          // Every channel, zero included (QA-33: a channel
                          // with no chats vanished, which read as "not
                          // counted" rather than "none").
                          for (final e in {
                            for (final k in _channelNames.keys) k: 0,
                            ...s.byChannel,
                          }.entries)
                            KeyValueRow(_channelNames[e.key] ?? e.key,
                                '${(e.value * 100 / channelTotal).round()}%  ·  ${fmtInt(e.value)}'),
                        ]),
                ),
                const SectionLabel('Agent productivity'),
                agents.isEmpty
                    ? SoftCard(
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
                if (!widget.serviceQuality)
                  ServiceQualitySection(_range, span.label),
                const SizedBox(height: 14),
                const Callout(
                    'Volume figures count conversations started in the selected '
                    'range. "Open right now" is the whole workspace today.'),
              ]);
            },
          ),
        ],
      ),
    );
  }
}
