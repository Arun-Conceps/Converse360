import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/api.dart';
import '../../core/broadcast_compose.dart';
import '../../core/campaign_pdf.dart';
import '../../core/campaign_report.dart';
import '../../state/access.dart';
import '../../core/models_more.dart';
import '../../core/theme.dart';
import '../../state/auth.dart';
import '../../state/campaign_report_data.dart';
import '../../state/data_c2.dart';
import '../../state/data_ops.dart';
import '../../state/data_more.dart';
import '../../state/data_tools.dart';
import '../../ui/c2.dart';
import '../../ui/polish.dart';
import '../../ui/widgets.dart';
import '../../ui/notification_bell.dart';
import '../../core/errors.dart';

// Campaign Manager workspace (handoff section 6). A campaign here IS a
// broadcast: the same rows, the same send pipeline as the web dashboard.
// Numbers are the provider-reported counters on `broadcasts`; nothing is
// inferred that Meta did not return.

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
                '${fmtInt(b.total)} recipients · ${b.templateName} · ${campaignWhen(b)}',
            trailing: StatusChip(b.status),
            onTap: () => showCampaignReport(context, b),
          ),
      ]);
}

/// A campaign's decision log (submitted / approved / rejected, with the
/// reason). QA-16: the reason was stored and never shown to anybody.
final approvalHistoryProvider = FutureProvider.autoDispose
    .family<List<Map<String, dynamic>>, String>((ref, id) async {
  final j = await ref
      .read(apiProvider)
      .request('GET', '/whatsapp/broadcast-approvals/$id') as Map<String, dynamic>;
  return [
    for (final e in (j['events'] as List? ?? const []))
      (e as Map).cast<String, dynamic>(),
  ];
});

/// The ONE campaign sheet, opened from Campaigns, Reports and Approvals.
/// There used to be two, with different percentages for the same campaign
/// (QA-08).
Future<void> showCampaignReport(BuildContext context, Broadcast b) =>
    showAppSheet<void>(context, builder: (_) => CampaignReportSheet(b));

/// Live: it re-reads the campaign from [broadcastsProvider], so cancelling,
/// pausing or resuming updates the open sheet. QA-36: the sheet was a
/// snapshot, and the code that tried to close it after a cancel popped the
/// wrong navigator (sheets open on the root one), so it went on saying
/// "Scheduled".
class CampaignReportSheet extends ConsumerStatefulWidget {
  const CampaignReportSheet(this.initial, {super.key});
  final Broadcast initial;
  @override
  ConsumerState<CampaignReportSheet> createState() =>
      _CampaignReportSheetState();
}

class _CampaignReportSheetState extends ConsumerState<CampaignReportSheet> {
  static String? _connectedNumber(dynamic j) {
    if (j is! Map || j['connected'] != true) return null;
    final info = j['phone_info'];
    return info is Map ? info['display_phone_number'] as String? : null;
  }

  /// Loads the recipients, details and approval trail, then builds the PDF.
  Future<void> _sharePdf(Broadcast b) async {
    final accountId = ref.read(accountIdProvider);
    final auth = ref.read(authProvider);
    final data = accountId == null
        ? null
        : await loadCampaignReportData(
            api: ref.read(apiProvider),
            accountId: accountId,
            b: b,
            workspace: auth.workspace?.name,
            // The workspace's connected number. Read directly: the
            // autoDispose health provider has no listener here.
            sendingNumber: ref
                .read(apiProvider)
                .request('GET', '/whatsapp/config')
                .then(_connectedNumber),
          );
    await shareCampaignPdf(b, data: data);
  }

  bool _busy = false;

  Broadcast get _b {
    for (final x in ref.watch(broadcastsProvider).value ?? const <Broadcast>[]) {
      if (x.id == widget.initial.id) return x;
    }
    return widget.initial;
  }

  Future<void> _run(String path, String done) async {
    setState(() => _busy = true);
    try {
      await ref.read(apiProvider).request('POST', path);
      ref.invalidate(broadcastsProvider);
      await ref.read(broadcastsProvider.future);
      if (mounted) toast(context, done);
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    } catch (_) {
      if (mounted) toast(context, 'Could not reach the server.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancel(Broadcast x) async {
    final ok = await showConfirm(
      context,
      icon: Icons.cancel_schedule_send_outlined,
      title: 'Cancel this campaign?',
      body: x.status == 'paused'
          ? '"${x.name}" stops here. Recipients not yet reached will not get it.'
          : '"${x.name}" will not be sent.',
      cancelLabel: 'Keep it',
      action: 'Cancel campaign',
      danger: true,
    );
    if (ok && mounted) {
      await _run('/whatsapp/broadcasts/${x.id}/cancel', 'Campaign cancelled.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final b = _b;
    final a = currentAccess(ref);
    final canOperate = a.createCampaigns || a.approveCampaigns;
    final out = wentOut(b);
    String share(int n) => '${fmtInt(n)} · ${pctOf(n, b.total)}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        Row(children: [
          Expanded(
            child: Text(b.name,
                style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w700)),
          ),
          StatusChip(b.status),
        ]),
        Text('Template ${b.templateName} · ${campaignWhen(b)}',
            style: TextStyle(color: C.muted, fontSize: 12.5)),
        const SizedBox(height: 8),
        if (out) ...[
          SoftCard(
            child: FunnelChart(
              [b.total, b.sent, b.delivered, b.read, b.replied],
              const ['Recipients', 'Sent', 'Delivered', 'Read', 'Replied'],
            ),
          ),
          const SizedBox(height: 4),
          KeyValueRow('Recipients', fmtInt(b.total)),
          KeyValueRow('Accepted by WhatsApp', share(b.sent)),
          KeyValueRow('Delivered', share(b.delivered)),
          KeyValueRow('Read', share(b.read)),
          KeyValueRow('Replied', share(b.replied)),
          KeyValueRow('Failed', share(b.failed)),
          // QA-08: whatever is left, so the rows add up to Recipients.
          if (notSentOf(b) > 0)
            KeyValueRow('Not sent (skipped)', share(notSentOf(b))),
          Text('Percentages are of the ${fmtInt(b.total)} recipients.',
              style: TextStyle(color: C.muted, fontSize: 12)),
          const Callout(
              'Read counts only include people whose WhatsApp shares read receipts.'),
        ] else ...[
          // QA-30: the audience size of a campaign that has not gone out.
          KeyValueRow('Audience', '${fmtInt(b.total)} contacts'),
          Callout(switch (b.status) {
            'pending_approval' =>
              'Waiting for an approver. Nothing is sent until it is approved.',
            'scheduled' => 'Nothing has been sent yet.',
            'queued' => 'Starting to send.',
            'rejected' => 'Rejected. It was never sent.',
            'cancelled' => 'Cancelled before it went out. Nothing was sent.',
            _ => 'Not sent.',
          }),
        ],
        if (b.status == 'rejected') _RejectionReason(b.id),
        if (b.failed > 0)
          Callout(
              '${b.failed == 1 ? '1 message' : '${fmtInt(b.failed)} messages'} could not be sent.',
              icon: Icons.error_outline),
        const SizedBox(height: 6),
        _PdfButton(onShare: () => _sharePdf(b)),
        // Migration 115: a running campaign can be paused and resumed; a
        // paused or scheduled one cancelled. The server decides; these only
        // appear where it would agree.
        if (canOperate && (b.status == 'queued' || b.status == 'sending'))
          AppButton('Pause sending',
              loading: _busy,
              onPressed: () => _run('/whatsapp/broadcasts/${b.id}/pause',
                  'Campaign paused.')),
        if (canOperate && b.status == 'paused') ...[
          AppButton('Resume sending',
              primary: true,
              loading: _busy,
              onPressed: () => _run('/whatsapp/broadcasts/${b.id}/resume',
                  'Campaign resumed.')),
          const Text(
            'Paused: nobody else receives it until you resume. Messages already sent stay sent.',
            style: TextStyle(fontSize: 12.5),
          ),
        ],
        if ((a.createCampaigns && b.status == 'scheduled') ||
            (canOperate && b.status == 'paused'))
          AppButton(
            b.status == 'paused' ? 'Cancel the rest' : 'Cancel scheduled campaign',
            danger: true,
            loading: _busy,
            onPressed: () => _cancel(b),
          ),
      ],
    );
  }
}

/// Builds the PDF and opens the share sheet; a failure says so instead of
/// doing nothing.
Future<void> sharePdfSafely(
    BuildContext context, Future<void> Function() share) async {
  try {
    await share();
  } catch (_) {
    if (context.mounted) toast(context, 'Could not create the PDF.');
  }
}

/// "Download PDF" on the report sheet, with its own busy state so the
/// sheet's action buttons are not disabled while the file is built.
class _PdfButton extends StatefulWidget {
  const _PdfButton({required this.onShare});
  final Future<void> Function() onShare;
  @override
  State<_PdfButton> createState() => _PdfButtonState();
}

class _PdfButtonState extends State<_PdfButton> {
  bool _busy = false;
  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
        onPressed: _busy
            ? null
            : () async {
                setState(() => _busy = true);
                await sharePdfSafely(context, widget.onShare);
                if (mounted) setState(() => _busy = false);
              },
        icon: _busy
            ? const AppLoader(size: 6)
            : Icon(Icons.picture_as_pdf_outlined, color: C.accent),
        label: Text(_busy ? 'Preparing PDF…' : 'Download PDF',
            style: TextStyle(color: C.accent, fontWeight: FontWeight.w600)),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size.fromHeight(kHit + 4),
          side: BorderSide(color: C.accent.withValues(alpha: 0.5)),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        ),
      );
}

/// The campaign funnel as columns. Its own widget, not ui/c2.dart's Bars:
/// Bars sizes its bars from a fixed height and overflowed by 2 px (more at
/// larger text). Here the bar is the FLEXIBLE part of each column, so the
/// value and label take whatever height the text needs and the bar gets
/// the rest: it cannot overflow at any text scale.
class FunnelChart extends StatelessWidget {
  const FunnelChart(this.values, this.labels, {super.key, this.height = 160});
  final List<int> values;
  final List<String> labels;
  final double height;

  @override
  Widget build(BuildContext context) {
    final maxV = values.fold<int>(0, (a, b) => b > a ? b : a);
    final top = maxV == 0 ? -1 : values.indexOf(maxV);
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.0);
    return Semantics(
      container: true,
      label: [
        for (var i = 0; i < values.length; i++)
          '${labels[i]}: ${fmtInt(values[i])}',
      ].join(', '),
      excludeSemantics: true,
      child: SizedBox(
        // Room for two lines of text grows with the text size.
        height: height + 24 * (scale - 1),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          spacing: 8,
          children: [
            for (var i = 0; i < values.length; i++)
              Expanded(
                child: Column(children: [
                  Text(fmtInt(values[i]),
                      maxLines: 1,
                      style: TextStyle(
                          fontSize: 11,
                          color: i == top ? C.fg : C.muted,
                          fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Expanded(
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(
                            begin: 0,
                            end: maxV == 0 ? 0 : values[i] / maxV),
                        duration: const Duration(milliseconds: 600),
                        curve: Curves.easeOutCubic,
                        builder: (_, f, _) => FractionallySizedBox(
                          heightFactor: f.clamp(0.03, 1.0),
                          widthFactor: 1,
                          child: Container(
                            decoration: BoxDecoration(
                              gradient: i == top ? kBrandGradient : null,
                              color: i == top ? null : C.accentSoft,
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(labels[i],
                        maxLines: 1,
                        style: TextStyle(fontSize: 10.5, color: C.muted)),
                  ),
                ]),
              ),
          ],
        ),
      ),
    );
  }
}

class _RejectionReason extends ConsumerWidget {
  const _RejectionReason(this.id);
  final String id;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final h = ref.watch(approvalHistoryProvider(id));
    final events = h.value ?? const [];
    Map<String, dynamic>? last;
    for (final e in events) {
      if (e['decision'] == 'rejected') last = e;
    }
    if (h.isLoading) return const SizedBox.shrink();
    if (last == null) return const SizedBox.shrink();
    final who = last['actor_name'] as String?;
    final reason = (last['reason'] as String?)?.trim();
    return Callout(
      [
        'Rejected${who == null ? '' : ' by $who'}.',
        (reason == null || reason.isEmpty) ? 'No reason was given.' : 'Reason: $reason',
      ].join(' '),
      icon: Icons.block,
    );
  }
}

// ---- Audience ------------------------------------------------------------------

class AudienceScreen extends ConsumerWidget {
  const AudienceScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stats = ref.watch(audienceStatsProvider);
    final segments = ref.watch(segmentsProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Audience'),
        actions: bellActions,
      ),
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
                Text('Audience database',
                    style: TextStyle(color: C.muted, fontSize: 12)),
                Headline(fmtInt(s.total)),
                Text(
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
              'People who opted out are removed from every campaign automatically, '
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
      appBar: AppBar(title: const Text('Campaign reports'),
        actions: [
          if (list.value?.isNotEmpty ?? false)
            IconButton(
              tooltip: 'Download PDF',
              icon: const Icon(Icons.picture_as_pdf_outlined),
              onPressed: () => sharePdfSafely(
                  context,
                  () => shareCampaignsPdf(list.value!,
                      workspace: ref.read(authProvider).workspace?.name)),
            ),
          ...bellActions,
        ],
      ),
      body: TabPage(
        onRefresh: () => ref.refresh(broadcastsProvider.future),
        children: [
          AsyncSection(
            list,
            onRetry: () => ref.invalidate(broadcastsProvider),
            data: (l) {
              final t = CampaignTotals(l);
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                KpiGrid([
                  Kpi(fmtInt(t.recipients), 'Recipients',
                      hint: '${fmtInt(t.campaigns)} campaigns sent'),
                  Kpi(fmtInt(t.delivered), 'Delivered',
                      hint: '${pctOf(t.delivered, t.recipients)} of recipients'),
                  Kpi(fmtInt(t.replied), 'Replies',
                      hint: '${pctOf(t.replied, t.recipients)} of recipients'),
                  Kpi(fmtInt(t.failed), 'Failed',
                      hint: '${pctOf(t.failed, t.recipients)} of recipients'),
                ]),
                const SectionLabel('Funnel, campaigns that went out'),
                SoftCard(
                  child: FunnelChart(
                    [t.recipients, t.sent, t.delivered, t.read, t.replied],
                    const ['Recipients', 'Sent', 'Delivered', 'Read', 'Replied'],
                  ),
                ),
                if (t.notSent > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                        '${fmtInt(t.notSent)} not sent (scheduled, waiting, rejected or cancelled) are listed below but not counted above.',
                        style: TextStyle(color: C.muted, fontSize: 12)),
                  ),
                SectionLabel('Campaigns',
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
/// Approval queue + send queue (handoff C03). With approval on, a campaign
/// created by someone without approval rights waits here until an admin or
/// owner approves or rejects it; approving is when it is charged and sent.
class ApprovalsScreen extends ConsumerWidget {
  const ApprovalsScreen({super.key});

  Future<void> _approve(BuildContext context, WidgetRef ref, PendingCampaign p) async {
    final ok = await showConfirm(
      context,
      icon: Icons.verified_outlined,
      title: 'Approve “${p.name}”?',
      body: p.scheduledAt != null && p.scheduledAt!.isAfter(DateTime.now())
          ? 'It will be sent to ${fmtInt(p.recipients)} contacts at ${fmtDate(p.scheduledAt)}.'
          : 'It will start sending to ${fmtInt(p.recipients)} contacts now.',
      cancelLabel: 'Back',
      action: 'Approve',
    );
    if (!ok) return;
    try {
      final status = await approveCampaign(ref.read(apiProvider), p.id);
      ref.invalidate(pendingApprovalsProvider);
      ref.invalidate(broadcastsProvider);
      if (context.mounted) {
        toast(context, status == 'scheduled' ? 'Approved and scheduled' : 'Approved: sending now');
      }
    } on ApiException catch (e) {
      if (context.mounted) toast(context, e.message);
    }
  }

  Future<void> _reject(BuildContext context, WidgetRef ref, PendingCampaign p) async {
    final ctl = TextEditingController();
    final ok = await showConfirm(
      context,
      icon: Icons.block,
      title: 'Reject “${p.name}”?',
      cancelLabel: 'Back',
      action: 'Reject',
      danger: true,
      extra: (_) => TextField(
        controller: ctl,
        maxLength: 500,
        decoration: const InputDecoration(labelText: 'Reason (shown to the creator)'),
      ),
    );
    final reason = ctl.text.trim();
    ctl.dispose();
    if (!ok) return;
    try {
      await rejectCampaign(ref.read(apiProvider), p.id, reason);
      ref.invalidate(pendingApprovalsProvider);
      ref.invalidate(broadcastsProvider);
      if (context.mounted) toast(context, 'Rejected');
    } on ApiException catch (e) {
      if (context.mounted) toast(context, e.message);
    }
  }

  /// C2-18: the submitter can take back a campaign nobody has decided on.
  /// It is the cancel route, which logs a "cancelled" approval event.
  Future<void> _withdraw(BuildContext context, WidgetRef ref, PendingCampaign p) async {
    final ok = await showConfirm(
      context,
      icon: Icons.undo_rounded,
      title: 'Withdraw “${p.name}”?',
      body: 'It leaves the approval queue and is cancelled. Nothing was sent.',
      cancelLabel: 'Back',
      action: 'Withdraw',
      danger: true,
    );
    if (!ok) return;
    try {
      await ref
          .read(apiProvider)
          .request('POST', '/whatsapp/broadcasts/${p.id}/cancel');
      ref.invalidate(pendingApprovalsProvider);
      ref.invalidate(broadcastsProvider);
      if (context.mounted) toast(context, 'Withdrawn');
    } on ApiException catch (e) {
      if (context.mounted) toast(context, e.message);
    }
  }

  Future<void> _pickMode(BuildContext context, WidgetRef ref, String current) async {
    final chosen = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('Campaign approval',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
          ),
          for (final e in approvalModes.entries)
            ListTile(
              leading: Icon(e.key == current
                  ? Icons.radio_button_checked
                  : Icons.radio_button_off,
                  color: C.accent),
              title: Text(e.value),
              onTap: () => Navigator.pop(c, e.key),
            ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (chosen == null || chosen == current || !context.mounted) return;
    await _save(context, ref, {'approval_mode': chosen},
        'Approval: ${approvalModes[chosen]}');
  }

  Future<void> _save(BuildContext context, WidgetRef ref,
      Map<String, Object?> changes, String done) async {
    try {
      await saveCampaignPolicy(ref.read(apiProvider), changes);
      ref.invalidate(campaignPolicyProvider);
      if (context.mounted) toast(context, done);
    } on ApiException catch (e) {
      if (context.mounted) toast(context, e.message);
    }
  }

  /// Spend controls: a recipient count, or empty for "no limit".
  Future<void> _editLimit(BuildContext context, WidgetRef ref, String key,
      String title, String help, int? current) async {
    final ctl = TextEditingController(text: current?.toString() ?? '');
    final ok = await showConfirm(
      context,
      icon: Icons.groups_2_outlined,
      title: title,
      body: help,
      action: 'Save',
      extra: (_) => TextField(
        controller: ctl,
        keyboardType: TextInputType.number,
        decoration: const InputDecoration(
            labelText: 'Recipients', hintText: 'Empty = no limit'),
      ),
    );
    final raw = ctl.text.trim();
    ctl.dispose();
    if (!ok || !context.mounted) return;
    final n = raw.isEmpty ? null : int.tryParse(raw);
    if (raw.isNotEmpty && (n == null || n < 1)) {
      toast(context, 'Enter a whole number, or leave it empty');
      return;
    }
    await _save(context, ref, {key: n}, n == null ? '$title removed' : '$title: ${fmtInt(n)}');
  }

  /// Money settings (migration 115): an amount in rupees, or empty.
  Future<void> _editMoney(BuildContext context, WidgetRef ref, String key,
      String title, String help, int? current, String currency,
      {bool allowEmpty = true}) async {
    final ctl = TextEditingController(
        text: current == null ? '' : (current / 100).toStringAsFixed(2));
    final ok = await showConfirm(
      context,
      icon: Icons.currency_rupee_rounded,
      title: title,
      body: help,
      action: 'Save',
      extra: (_) => TextField(
        controller: ctl,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(
            prefixText: currency == 'INR' ? '₹ ' : '$currency ',
            hintText: allowEmpty ? 'Empty = none' : 'e.g. 0.86'),
      ),
    );
    final raw = ctl.text;
    ctl.dispose();
    if (!ok || !context.mounted) return;
    int? minor;
    try {
      minor = parseMoneyToMinor(raw);
    } on FormatException catch (e) {
      toast(context, e.message);
      return;
    }
    await _save(context, ref, {key: minor},
        minor == null ? '$title removed' : '$title: ${formatMinor(minor, currency)}');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(broadcastsProvider);
    final pending = ref.watch(pendingApprovalsProvider);
    final policy = ref.watch(campaignPolicyProvider);
    final mode = policy.whenData((p) => p.mode);
    final role = ref.watch(authProvider).workspace?.role;
    final admin = isAdminRole(role);
    // QA-10: approving follows the campaign_approver grant as well as the
    // admin role — the same rule the API applies (canApproveCampaigns).
    // Changing the approval SETTINGS stays admin-only.
    final canApprove = currentAccess(ref).approveCampaigns;
    final me = Supabase.instance.client.auth.currentUser?.id;
    return Scaffold(
      appBar: AppBar(title: const Text('Approvals & send queue')),
      body: TabPage(
        onRefresh: () async {
          ref.invalidate(pendingApprovalsProvider);
          ref.invalidate(campaignPolicyProvider);
          ref.invalidate(broadcastsProvider);
          await ref.read(broadcastsProvider.future);
        },
        children: [
          policy.when(
            data: (p) => MenuGroup([
              MenuRow(
                icon: Icons.verified_user_outlined,
                title: 'Campaign approval',
                subtitle: approvalModes[p.mode] ?? p.mode,
                onTap: admin ? () => _pickMode(context, ref, p.mode) : null,
                trailing: admin ? null : Text('Set by admins',
                    style: TextStyle(color: C.muted, fontSize: 11)),
              ),
              MenuRow(
                icon: Icons.groups_outlined,
                title: 'Approval above',
                subtitle: p.approvalAbove == null
                    ? 'No size threshold'
                    : 'Campaigns to more than ${fmtInt(p.approvalAbove!)} contacts always need approval',
                onTap: admin
                    ? () => _editLimit(context, ref, 'approval_above_recipients',
                        'Approval threshold',
                        'Campaigns to more people than this need an admin to approve, whoever creates them.',
                        p.approvalAbove)
                    : null,
              ),
              MenuRow(
                icon: Icons.block,
                title: 'Maximum per campaign',
                subtitle: p.maxRecipients == null
                    ? 'No ceiling (your plan’s message limit still applies)'
                    : 'Up to ${fmtInt(p.maxRecipients!)} contacts per campaign',
                onTap: admin
                    ? () => _editLimit(context, ref, 'max_recipients',
                        'Maximum per campaign',
                        'A campaign to more people than this is refused.',
                        p.maxRecipients)
                    : null,
              ),
              MenuRow(
                icon: Icons.currency_rupee,
                title: 'Cost per message (estimate)',
                subtitle:
                    '${formatMinor(p.rateMinor, p.currency)}${p.rateIsDefault ? ' · default, check Meta’s current rate' : ''}',
                onTap: admin
                    ? () => _editMoney(context, ref, 'message_rate_minor',
                        'Cost per message',
                        'Used to estimate a campaign’s cost before it is sent. Meta bills you directly; set this to your usual marketing rate. Empty = default.',
                        p.rateIsDefault ? null : p.rateMinor, p.currency)
                    : null,
              ),
              MenuRow(
                icon: Icons.savings_outlined,
                title: 'Maximum spend per campaign',
                subtitle: p.maxSpendMinor == null
                    ? 'No spend ceiling'
                    : 'Campaigns estimated above ${formatMinor(p.maxSpendMinor!, p.currency)} are refused',
                onTap: admin
                    ? () => _editMoney(context, ref, 'max_spend_minor',
                        'Maximum spend per campaign',
                        'A campaign whose estimated cost is above this is refused, whoever creates it.',
                        p.maxSpendMinor, p.currency)
                    : null,
              ),
            ]),
            loading: () => const SizedBox(height: 8),
            error: (e, _) => Callout('Approval settings unavailable. ${friendlyError(e)}'),
          ),
          AsyncSection(
            pending,
            onRetry: () => ref.invalidate(pendingApprovalsProvider),
            data: (l) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SectionLabel('Waiting for approval',
                  trailing: Text('${l.length}',
                      style: TextStyle(color: C.muted, fontSize: 12))),
              if (l.isEmpty)
                const EmptyState('No campaign is waiting for approval')
              else
                for (final p in l)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: SoftCard(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 6,
                          children: [
                            Text(p.name,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w600, fontSize: 15)),
                            KeyValueRow('Template', p.template),
                            KeyValueRow('Audience', '${fmtInt(p.recipients)} contacts'),
                            if (p.objective != null)
                              KeyValueRow('Objective',
                                  Objective.fromWire(p.objective)?.label ?? p.objective),
                            if (p.estimatedCostMinor != null)
                              KeyValueRow('Estimated cost',
                                  formatMinor(p.estimatedCostMinor!, p.currency)),
                            if (p.spendCapMinor != null)
                              KeyValueRow('Spend cap',
                                  formatMinor(p.spendCapMinor!, p.currency)),
                            KeyValueRow('Submitted by', p.submittedBy),
                            if (p.requestedApproverId != null &&
                                p.requestedApproverId == Supabase.instance.client.auth.currentUser?.id)
                              const Callout('You were asked to approve this one.',
                                  icon: Icons.notifications_active_outlined),
                            KeyValueRow('Send', p.scheduledAt == null
                                ? 'As soon as approved'
                                : fmtDate(p.scheduledAt)),
                            if (p.submittedById == me &&
                                (!canApprove || mode.value == 'everyone'))
                              // Your own, and you may not approve it: say so
                              // and offer the way back.
                              Row(spacing: 10, children: [
                                Expanded(
                                  child: Text('Waiting for another approver.',
                                      style: TextStyle(color: C.muted, fontSize: 12)),
                                ),
                                OutlinedButton(
                                  onPressed: () => _withdraw(context, ref, p),
                                  child: const Text('Withdraw'),
                                ),
                              ])
                            else if (canApprove)
                              Row(spacing: 10, children: [
                                Expanded(
                                  child: OutlinedButton(
                                    onPressed: () => _reject(context, ref, p),
                                    child: const Text('Reject'),
                                  ),
                                ),
                                Expanded(
                                  child: FilledButton(
                                    style: FilledButton.styleFrom(
                                        backgroundColor: C.accent),
                                    onPressed: mode.value == 'everyone' &&
                                            p.submittedById == me
                                        ? null
                                        : () => _approve(context, ref, p),
                                    child: Text(mode.value == 'everyone' &&
                                            p.submittedById == me
                                        ? 'Needs another admin'
                                        : 'Approve'),
                                  ),
                                ),
                              ])
                            else
                              Text('An admin or an approver approves this.',
                                  style: TextStyle(color: C.muted, fontSize: 12)),
                          ]),
                    ),
                  ),
            ]),
          ),
          AsyncSection(
            list,
            onRetry: () => ref.invalidate(broadcastsProvider),
            data: (l) {
              final queued = l
                  .where((b) => const {'scheduled', 'queued', 'sending'}.contains(b.status))
                  .toList();
              final rejected = l.where((b) => b.status == 'rejected').take(10).toList();
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                SectionLabel('Waiting to send',
                    trailing: Text('${queued.length}',
                        style: TextStyle(color: C.muted, fontSize: 12))),
                queued.isEmpty
                    ? const EmptyState('Nothing is waiting to send')
                    : CampaignList(queued),
                if (rejected.isNotEmpty) ...[
                  const SectionLabel('Recently rejected'),
                  CampaignList(rejected),
                ],
              ]);
            },
          ),
        ],
      ),
    );
  }
}
