import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/campaign_pdf.dart';
import '../core/campaign_report.dart';
import '../core/models_more.dart';
import '../state/access.dart';
import '../state/auth.dart';
import '../core/theme.dart';
import '../state/data_more.dart';
import '../ui/widgets.dart';
import '../ui/notification_bell.dart';
import '../ui/c2.dart' show Callout;
import 'c2/campaign_screens.dart' show showCampaignReport, sharePdfSafely;
import '../core/errors.dart';
import '../ui/polish.dart';

/// Broadcast reports, the template list, and "New broadcast" (spec 3.5).
///
/// Creating a broadcast shipped together with opt-out handling (spec 3.4,
/// migration 102): contacts who replied STOP are skipped by the API on every
/// audience, so nothing on the phone can message them. A broadcast can be
/// scheduled (migration 103); until it goes out it can be cancelled from its
/// report sheet.
class SendScreen extends ConsumerStatefulWidget {
  const SendScreen({super.key});
  @override
  ConsumerState<SendScreen> createState() => _SendScreenState();
}

class _SendScreenState extends ConsumerState<SendScreen> {
  bool _reports = true;

  // The last card must clear the "New campaign" button as well as the bar.
  EdgeInsets _listPadding(BuildContext context) => EdgeInsets.fromLTRB(
    16,
    4,
    16,
    16 +
        MediaQuery.paddingOf(context).bottom +
        (currentAccess(ref).createCampaigns ? 72 : 0),
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Campaigns'), titleSpacing: 16,
        actions: [
          // The whole report list as a PDF (campaign_pdf.dart).
          if (_reports &&
              (ref.watch(broadcastsProvider).value?.isNotEmpty ?? false))
            IconButton(
              tooltip: 'Download PDF',
              icon: const Icon(Icons.picture_as_pdf_outlined),
              onPressed: () => sharePdfSafely(
                context,
                () => shareCampaignsPdf(ref.read(broadcastsProvider).value!,
                    workspace: ref.read(authProvider).workspace?.name),
              ),
            ),
          ...bellActions,
        ],
      ),
      // Only Campaign Managers (or owners/admins) create campaigns; an
      // approver without that grant reviews here but cannot start one.
      //
      // QA-01: this tab sits inside the shell, whose Scaffold extends the
      // body BEHIND the floating nav bar. The bar's height arrives here as
      // the body's bottom `padding`, but FAB placement reads `viewPadding`,
      // which does not include it — so the button was drawn under the bar.
      // Lift it by that padding.
      floatingActionButton: currentAccess(ref).createCampaigns
          ? Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.paddingOf(context).bottom,
              ),
              // Shaded like every call to action (GradientButton).
              // IntrinsicWidth: the button centres its label, which would
              // otherwise stretch it across the FAB slot.
              child: IntrinsicWidth(child: GradientButton(
                label: 'New campaign',
                icon: Icons.campaign_outlined,
                expand: false,
                height: 56,
                radius: 18,
                onPressed: () => context.push('/broadcasts/new'),
              )),
            )
          : null,
      body: MaxWidth(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: _Segmented(
                reports: _reports,
                onChanged: (v) => setState(() => _reports = v),
              ),
            ),
            // Switching tabs slides the new list in from the side it sits
            // on (Reports left, Templates right) while the old one fades.
            Expanded(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 320),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, anim) {
                  final fromLeft = child.key == const ValueKey('reports');
                  return FadeTransition(
                    opacity: anim,
                    child: SlideTransition(
                      position: Tween(
                        begin: Offset(fromLeft ? -0.08 : 0.08, 0),
                        end: Offset.zero,
                      ).animate(anim),
                      child: child,
                    ),
                  );
                },
                child: KeyedSubtree(
                  key: ValueKey(_reports ? 'reports' : 'templates'),
                  child: _reports ? _reportsList() : _templatesList(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---- reports ---------------------------------------------------------------

  Widget _reportsList() {
    final b = ref.watch(broadcastsProvider);
    return b.when(
      loading: () => const LoadingView(label: 'Loading campaigns…'),
      error: (e, _) => EmptyState('Could not load campaigns', hint: friendlyError(e)),
      data: (list) => list.isEmpty
          ? const _Empty(
              icon: Icons.campaign_outlined,
              title: 'No campaigns yet',
              hint: 'Tap New campaign to send one. Results show here.',
            )
          : RefreshIndicator(
              onRefresh: () async => ref.refresh(broadcastsProvider.future),
              child: ListView.separated(
                padding: _listPadding(context),
                itemCount: list.length,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (_, i) =>
                    _BroadcastCard(x: list[i], onTap: () => _report(list[i])),
              ),
            ),
    );
  }

  /// The shared, live sheet (campaign_screens.dart): one set of numbers
  /// for a campaign wherever it is opened (QA-08, QA-36).
  void _report(Broadcast x) => showCampaignReport(context, x);

  // ---- templates -------------------------------------------------------------

  bool _synced = false;

  /// QA-31: template statuses are a copy of Meta's, refreshed only when
  /// somebody syncs, so a template Meta had approved still read "Pending"
  /// next to a campaign that used it. Admins sync from Meta here (the API
  /// route is admin-only); everyone else re-reads the stored copy.
  ///
  /// QA-31 (reopened in 1.6.1): a failed sync was swallowed, so a status
  /// that could not be refreshed looked current. When Meta cannot be
  /// reached (most often: the WhatsApp connection needs reconnecting) the
  /// list now says its statuses are the last known ones.
  bool _syncFailed = false;

  Future<void> _refreshTemplates() async {
    final role = ref.read(authProvider).workspace?.role;
    if (role == 'owner' || role == 'admin') {
      var failed = false;
      try {
        await ref.read(apiProvider).request('POST', '/whatsapp/templates/sync');
      } catch (_) {
        // The stored copy is still worth showing, but say it may be stale.
        failed = true;
      }
      if (mounted) setState(() => _syncFailed = failed);
    }
    ref.invalidate(templatesProvider);
    await ref.read(templatesProvider.future);
  }

  Widget _templatesList() {
    if (!_synced) {
      _synced = true;
      Future.microtask(_refreshTemplates);
    }
    final t = ref.watch(templatesProvider);
    return t.when(
      loading: () => const LoadingView(label: 'Loading templates…'),
      error: (e, _) => EmptyState('Could not load templates', hint: friendlyError(e)),
      data: (list) => list.isEmpty
          ? const _Empty(
              icon: Icons.description_outlined,
              title: 'No templates yet',
              hint: 'WhatsApp templates you create on the web show up here.',
            )
          : RefreshIndicator(
              onRefresh: _refreshTemplates,
              child: ListView.separated(
                padding: _listPadding(context),
                itemCount: list.length + (_syncFailed ? 1 : 0),
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (_, i) {
                  if (_syncFailed) {
                    if (i == 0) {
                      return const Callout(
                          'Could not refresh statuses from Meta, so these are '
                          'the last known ones. If this keeps happening, '
                          'reconnect your WhatsApp number on the web.',
                          icon: Icons.sync_problem_outlined);
                    }
                    i -= 1;
                  }
                  return _TemplateCard(
                      x: list[i], onTap: () => _template(list[i]));
                },
              ),
            ),
    );
  }

  void _template(Template x) => showAppSheet<void>(
    context,
    builder: (_) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        Text(
          x.name,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
        ),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            StatusChip(x.status),
            if (x.category.isNotEmpty) _Category(x.category),
          ],
        ),
        _Bubble(x.body),
        if (x.rejectionReason != null)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: C.badSoft,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              'Meta said: ${x.rejectionReason}',
              style: TextStyle(color: C.bad),
            ),
          ),
      ],
    ),
  );
}

/// Two-option switch: a white track with a gradient pill that SLIDES to the
/// chosen side (it used to snap), labels cross-fading between muted and white.
class _Segmented extends StatelessWidget {
  const _Segmented({required this.reports, required this.onChanged});
  final bool reports;
  final ValueChanged<bool> onChanged;

  static const _dur = Duration(milliseconds: 300);

  @override
  Widget build(BuildContext context) {
    Widget side(bool value, IconData icon, String label) {
      final on = reports == value;
      final fg = on ? (C.dark ? C.onAccent : Colors.white) : C.muted;
      return Expanded(
        child: Semantics(
          button: true,
          selected: on,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onChanged(value),
            child: SizedBox(
              height: kHit,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                spacing: 6,
                children: [
                  TweenAnimationBuilder<Color?>(
                    tween: ColorTween(end: fg),
                    duration: _dur,
                    builder: (_, c, _) => Icon(icon, size: 18, color: c),
                  ),
                  AnimatedDefaultTextStyle(
                    duration: _dur,
                    style: TextStyle(
                      color: fg,
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                    child: Text(label),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: cardDecoration(radius: 99),
      child: Stack(
        children: [
          Positioned.fill(
            child: AnimatedAlign(
              duration: _dur,
              curve: Curves.easeOutCubic,
              alignment:
                  reports ? Alignment.centerLeft : Alignment.centerRight,
              child: FractionallySizedBox(
                widthFactor: 0.5,
                heightFactor: 1,
                child: Container(
                  decoration: BoxDecoration(
                    gradient: kBrandGradient,
                    borderRadius: BorderRadius.circular(99),
                    boxShadow: [
                      BoxShadow(
                        color: C.accent.withValues(alpha: 0.28),
                        blurRadius: 10,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Row(
            children: [
              side(true, Icons.insights_outlined, 'Reports'),
              side(false, Icons.description_outlined, 'Templates'),
            ],
          ),
        ],
      ),
    );
  }
}

class _BroadcastCard extends StatelessWidget {
  const _BroadcastCard({required this.x, required this.onTap});
  final Broadcast x;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final out = wentOut(x);
    final readPct = x.total == 0 ? 0 : (x.read * 100 / x.total).round();
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Ink(
          decoration: cardDecoration(),
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 10,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 12,
                children: [
                  IconTile(Icons.campaign_outlined, filled: x.status == 'sent'),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 3,
                      children: [
                        Text(
                          x.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 15,
                            height: 1.25,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          campaignWhen(x),
                          style: TextStyle(
                            color: C.muted,
                            fontSize: 12.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  StatusChip(x.status),
                ],
              ),
              // QA-30: before it goes out, the audience size is the number
              // that matters; zeros for sent/read said nothing.
              if (!out)
                _Metric(Icons.groups_2_outlined, '${x.total}',
                    x.total == 1 ? 'recipient' : 'recipients'),
              if (out) ...[
                Row(
                  spacing: 16,
                  children: [
                    _Metric(Icons.send_outlined, '${x.sent}/${x.total}', 'sent'),
                    _Metric(Icons.visibility_outlined, '$readPct%', 'read'),
                    if (x.replied > 0)
                      _Metric(Icons.reply_outlined, '${x.replied}', 'replied'),
                  ],
                ),
                ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: LinearProgressIndicator(
                    value: readPct / 100,
                    minHeight: 6,
                    color: C.accent,
                    backgroundColor: C.accentSoft,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric(this.icon, this.value, this.label);
  final IconData icon;
  final String value;
  final String label;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 4,
    children: [
      Icon(icon, size: 15, color: C.accent),
      Text(
        value,
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
      Text(label, style: TextStyle(fontSize: 12.5, color: C.muted)),
    ],
  );
}

class _TemplateCard extends StatelessWidget {
  const _TemplateCard({required this.x, required this.onTap});
  final Template x;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.transparent,
    child: InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Ink(
        decoration: cardDecoration(),
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 10,
          children: [
            Row(
              spacing: 12,
              children: [
                const IconTile(Icons.description_outlined, size: 38),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: [
                      Text(
                        x.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (x.category.isNotEmpty)
                        Text(
                          _Category.pretty(x.category),
                          style: TextStyle(color: C.muted, fontSize: 12),
                        ),
                    ],
                  ),
                ),
                StatusChip(x.status),
              ],
            ),
            _Bubble(x.body, maxLines: 2),
          ],
        ),
      ),
    ),
  );
}

/// The template text drawn like the WhatsApp message the customer receives.
class _Bubble extends StatelessWidget {
  const _Bubble(this.text, {this.maxLines});
  final String text;
  final int? maxLines;
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
    decoration: BoxDecoration(
      color: C.out,
      borderRadius: BorderRadius.only(
        topLeft: Radius.circular(4),
        topRight: Radius.circular(14),
        bottomLeft: Radius.circular(14),
        bottomRight: Radius.circular(14),
      ),
    ),
    child: Text(
      text,
      maxLines: maxLines,
      overflow: maxLines == null ? null : TextOverflow.ellipsis,
      style: TextStyle(fontSize: 13.5, height: 1.4, color: C.fg),
    ),
  );
}

class _Category extends StatelessWidget {
  const _Category(this.category);
  final String category;
  static String pretty(String c) {
    final s = c.toLowerCase().replaceAll('_', ' ');
    return s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';
  }

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
    decoration: BoxDecoration(
      color: C.surface2,
      borderRadius: BorderRadius.circular(99),
    ),
    child: Text(
      pretty(category),
      style: TextStyle(
        color: C.muted,
        fontSize: 11.5,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

class _Empty extends StatelessWidget {
  const _Empty({required this.icon, required this.title, required this.hint});
  final IconData icon;
  final String title;
  final String hint;
  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 10,
        children: [
          CircleAvatar(
            radius: 36,
            backgroundColor: C.accentSoft,
            child: Icon(icon, size: 34, color: C.accent),
          ),
          const SizedBox(height: 4),
          Text(
            title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          Text(
            hint,
            textAlign: TextAlign.center,
            style: TextStyle(color: C.muted, height: 1.4),
          ),
        ],
      ),
    ),
  );
}
