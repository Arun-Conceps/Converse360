import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/api.dart';
import '../core/autopay.dart';
import '../core/theme.dart';
import '../state/auth.dart';
import '../state/autopay.dart';
import '../ui/widgets.dart';

/// More → Plan & billing: the Autopay switch.
///
/// ON  = Razorpay charges the plan every cycle on a card / UPI mandate.
/// OFF = manual pay.
///
/// Turning it on opens Razorpay's hosted authorisation page in the browser
/// (no payment SDK inside the app). Razorpay then tells the API by webhook,
/// so when the user comes back the screen refetches rather than assuming.
/// Owner-only, like the API routes behind it.
class BillingScreen extends ConsumerStatefulWidget {
  const BillingScreen({super.key});

  @override
  ConsumerState<BillingScreen> createState() => _BillingScreenState();
}

class _BillingScreenState extends ConsumerState<BillingScreen>
    with WidgetsBindingObserver {
  bool _busy = false;

  /// Set while the user is away authorising in the browser.
  bool _awaitingBrowser = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _awaitingBrowser) {
      ref.invalidate(autopayProvider);
    }
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(behavior: SnackBarBehavior.floating, content: Text(text)),
    );
  }

  String _errorText(Object e) =>
      e is ApiException ? e.message : 'Something went wrong. Please try again.';

  Future<void> _turnOn() async {
    setState(() => _busy = true);
    try {
      final res = await ref
          .read(apiProvider)
          .request('POST', '$autopayPath/enable', body: const {});
      final setup = Map<String, dynamic>.from(res as Map);
      final url = setup['shortUrl'] as String?;
      if (url == null || url.isEmpty) {
        _snack('Could not open the payment page. Try again from the web dashboard.');
        return;
      }
      final first = setup['firstChargeAt'] as String?;
      final opened = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
      if (!opened) {
        _snack('Could not open the browser.');
        return;
      }
      _awaitingBrowser = true;
      _snack(
        first != null
            ? 'Authorise autopay in the browser. Nothing is charged until '
                '${formatDay(DateTime.parse(first).toLocal())}.'
            : 'Authorise autopay in the browser, then come back here.',
      );
    } catch (e) {
      _snack(_errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
      ref.invalidate(autopayProvider);
    }
  }

  Future<void> _turnOff(AutopayState s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Turn off autopay?'),
        content: Text(
          'Nothing more will be charged automatically.'
          '${s.periodEndsAt != null ? ' Your plan stays active until ${formatDay(s.periodEndsAt!)}; after that you need to pay manually.' : ' You will need to pay manually.'}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep autopay'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: C.bad),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Turn off'),
          ),
        ],
      ),
    );
    if (ok != true) return;

    setState(() => _busy = true);
    try {
      await ref
          .read(apiProvider)
          .request('POST', '$autopayPath/disable', body: const {});
      _awaitingBrowser = false;
      _snack('Autopay is off. You will pay manually from now on.');
    } catch (e) {
      _snack(_errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
      ref.invalidate(autopayProvider);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isOwner = ref.watch(authProvider).workspace?.role == 'owner';
    final async = ref.watch(autopayProvider);

    // Once the webhook has landed, stop waiting.
    final current = async.asData?.value;
    if (current != null && current.status != 'pending') _awaitingBrowser = false;

    return Scaffold(
      appBar: AppBar(title: const Text('Plan & billing')),
      body: MaxWidth(
        child: !isOwner
            ? const EmptyState(
                'Only the workspace owner can manage billing',
                hint: 'Ask them if you need to change how the plan is paid.',
              )
            : RefreshIndicator(
                onRefresh: () => ref.refresh(autopayProvider.future),
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    async.when(
                      loading: () => const Padding(
                        padding: EdgeInsets.all(40),
                        child: Center(child: CircularProgressIndicator()),
                      ),
                      error: (e, _) => _ErrorCard(
                        message: _errorText(e),
                        onRetry: () => ref.invalidate(autopayProvider),
                      ),
                      data: (s) => s == null
                          ? const SizedBox.shrink()
                          : _AutopayCard(
                              state: s,
                              busy: _busy,
                              awaitingBrowser: _awaitingBrowser,
                              onToggle: (on) =>
                                  on ? _turnOn() : _turnOff(s),
                              onRefresh: () => ref.invalidate(autopayProvider),
                            ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}

class _AutopayCard extends StatelessWidget {
  const _AutopayCard({
    required this.state,
    required this.busy,
    required this.awaitingBrowser,
    required this.onToggle,
    required this.onRefresh,
  });
  final AutopayState state;
  final bool busy;
  final bool awaitingBrowser;
  final ValueChanged<bool> onToggle;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final s = state;
    return Container(
      decoration: cardDecoration(radius: 18),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Row(
            spacing: 12,
            children: [
              const IconTile(Icons.autorenew),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(
                      'Autopay',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                    ),
                    Text(
                      'Charge the plan automatically by card or UPI. '
                      'When off, you pay manually.',
                      style: TextStyle(color: C.muted, fontSize: 12.5),
                    ),
                  ],
                ),
              ),
              if (busy)
                const SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                Switch(
                  value: s.enabled,
                  activeThumbColor: Colors.white,
                  activeTrackColor: C.accent,
                  onChanged: s.canToggle ? onToggle : null,
                ),
            ],
          ),
          if (s.status == 'halted') BannerStrip(s.summary) else Text(
            s.summary,
            style: const TextStyle(color: C.muted, fontSize: 13),
          ),
          if (awaitingBrowser && s.status == 'pending')
            Row(
              spacing: 8,
              children: [
                const Expanded(
                  child: Text(
                    'Finished in the browser? It can take a few seconds to show here.',
                    style: TextStyle(color: C.muted, fontSize: 12.5),
                  ),
                ),
                TextButton(onPressed: onRefresh, child: const Text('Check again')),
              ],
            ),
          const Divider(height: 1),
          _Line('Payment mode', s.enabled ? 'Autopay' : 'Manual pay'),
          if (s.planDisplayName != null && s.amountPaise != null)
            _Line(s.planDisplayName!, '${s.price} / ${s.per}'),
          if (s.enabled && s.nextChargeAt != null)
            _Line('Next charge', formatDay(s.nextChargeAt!)),
          if (!s.enabled && s.periodEndsAt != null)
            _Line('Paid until', formatDay(s.periodEndsAt!)),
        ],
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line(this.label, this.value);
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => Row(
        children: [
          Expanded(
            child: Text(label, style: const TextStyle(color: C.muted, fontSize: 13)),
          ),
          Text(value, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
        ],
      );
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => Container(
        decoration: cardDecoration(radius: 18),
        padding: const EdgeInsets.all(16),
        child: Column(
          spacing: 10,
          children: [
            Text(message, textAlign: TextAlign.center),
            AppButton('Retry', onPressed: onRetry),
          ],
        ),
      );
}
