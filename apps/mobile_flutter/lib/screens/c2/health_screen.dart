import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/inbox_logic.dart';
import '../../core/theme.dart';
import '../../state/auth.dart';
import '../../state/data_c2.dart';
import '../../state/data_more.dart';
import '../../ui/c2.dart';
import '../../ui/widgets.dart';

/// M05 account health. Each row is a real check with what it is based on;
/// "unknown" is never painted as healthy.
class HealthScreen extends ConsumerStatefulWidget {
  const HealthScreen({super.key});
  @override
  ConsumerState<HealthScreen> createState() => _HealthScreenState();
}

class _HealthScreenState extends ConsumerState<HealthScreen> {
  DateTime _checkedAt = DateTime.now();

  Future<void> _run() async {
    ref.invalidate(whatsappHealthProvider);
    ref.invalidate(templatesProvider);
    ref.invalidate(creditsProvider);
    ref.invalidate(lastInboundProvider);
    ref.invalidate(planInfoProvider);
    setState(() => _checkedAt = DateTime.now());
    await ref.read(whatsappHealthProvider.future).catchError(
        (_) => const WhatsAppHealth(connected: false));
    if (mounted) toast(context, 'Health check completed');
  }

  @override
  Widget build(BuildContext context) {
    final wa = ref.watch(whatsappHealthProvider);
    final templates = ref.watch(templatesProvider);
    final credits = ref.watch(creditsProvider);
    final inbound = ref.watch(lastInboundProvider);
    final standing = ref.watch(authProvider).workspace?.standing;

    (String, PillTone) waState() => wa.when(
          data: (h) => h.connected
              ? ('Connected', PillTone.ok)
              : (h.reason == 'no_config' ? 'Not connected' : 'Attention', PillTone.warn),
          loading: () => ('Checking', PillTone.plain),
          error: (_, _) => ('Unknown', PillTone.plain),
        );

    (String, PillTone) quality() {
      final q = wa.value?.quality?.toUpperCase();
      return switch (q) {
        'GREEN' => ('High', PillTone.ok),
        'YELLOW' => ('Medium', PillTone.warn),
        'RED' => ('Low', PillTone.bad),
        _ => ('Unknown', PillTone.plain),
      };
    }

    (String, PillTone) tpl() {
      final list = templates.value;
      if (list == null) return ('Checking', PillTone.plain);
      final ok = list.where((t) => t.status.toUpperCase() == 'APPROVED').length;
      return ('$ok of ${list.length} approved',
          ok > 0 ? PillTone.ok : PillTone.warn);
    }

    (String, PillTone) inboundState() {
      if (inbound.isLoading) return ('Checking', PillTone.plain);
      final t = inbound.value;
      if (t == null) return ('No messages yet', PillTone.plain);
      final age = DateTime.now().difference(t);
      return ('${relativeTime(t)} ago',
          age.inDays >= 3 ? PillTone.warn : PillTone.ok);
    }

    (String, PillTone) ai() {
      final c = credits.value;
      if (c == null) return (credits.hasError ? 'Unknown' : 'Checking', PillTone.plain);
      if (c.ownKey) return ('Own key', PillTone.ok);
      return c.balance <= 0
          ? ('No credits', PillTone.bad)
          : (c.low ? 'Low credits' : 'Operational', c.low ? PillTone.warn : PillTone.ok);
    }

    (String, PillTone) billing() => switch (standing) {
          'good' => ('Active', PillTone.ok),
          'grace' => ('Payment late', PillTone.warn),
          'lapsed' => ('Lapsed', PillTone.bad),
          _ => ('Unknown', PillTone.plain),
        };

    final checks = [
      ('WhatsApp number', waState(), wa.value?.phone ?? wa.value?.message),
      ('Number quality rating', quality(), 'As rated by Meta'),
      ('Message templates', tpl(), 'Synced with Meta'),
      ('Inbound messages', inboundState(), 'Last customer message received'),
      ('AI gateway', ai(), 'Credit mode and balance'),
      ('Billing', billing(), 'Workspace subscription'),
    ];
    final allGood = checks.every((c) => c.$2.$2 == PillTone.ok);

    return Scaffold(
      appBar: AppBar(title: const Text('Account health')),
      body: TabPage(onRefresh: _run, children: [
        KpiGrid([
          Kpi(
              wa.isLoading
                  ? null
                  : (wa.value?.connected == true ? 'Connected' : 'Check'),
              'WhatsApp'),
          Kpi(allGood ? 'Healthy' : 'Attention', 'Account health'),
        ]),
        SectionLabel('Connection checks',
            trailing: Text('Checked ${relativeTime(_checkedAt)} ago',
                style: const TextStyle(color: C.muted, fontSize: 12))),
        MenuGroup([
          for (final c in checks)
            MenuRow(
              icon: Icons.check,
              leading: Icon(
                  c.$2.$2 == PillTone.ok
                      ? Icons.check_circle
                      : c.$2.$2 == PillTone.plain
                          ? Icons.help_outline
                          : Icons.error_outline,
                  color: c.$2.$2 == PillTone.ok
                      ? C.accent
                      : c.$2.$2 == PillTone.bad
                          ? C.bad
                          : c.$2.$2 == PillTone.warn
                              ? C.warn
                              : C.muted),
              title: c.$1,
              subtitle: c.$3,
              trailing: Pill(c.$2.$1, tone: c.$2.$2),
            ),
        ]),
        const SizedBox(height: 14),
        QuickActions([
          QuickAction('Run health check',
              icon: Icons.refresh, onTap: _run),
          QuickAction('Ask an expert',
              icon: Icons.support_agent, onTap: () => context.push('/support')),
        ]),
        const SizedBox(height: 14),
        const Callout(
            'WhatsApp is verified live with Meta by the server; your access token '
            'never reaches this phone.'),
      ]),
    );
  }
}
