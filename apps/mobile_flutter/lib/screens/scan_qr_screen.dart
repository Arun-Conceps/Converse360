import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../core/api.dart';
import '../core/theme.dart';
import '../state/auth.dart';
import '../ui/polish.dart';
import '../ui/widgets.dart' show cardDecoration;

/// Scans the QR on the web login page and approves it, signing the web in as
/// the account this phone is signed in to. The QR is `c360qr:<id>:<secret>`.
///
/// Full-screen camera behind a dimmed overlay with a rounded window, glowing
/// corners and a sweeping scan line. A detected code is NOT approved straight
/// away: a bottom card shows where the sign-in was started (browser, IP,
/// when, from `peek`) and asks Allow / Deny, so a QR somebody else started
/// (QR phishing) is visible before it can sign them in as you. Success plays
/// a check with expanding rings on a light page; a refusal flashes the frame
/// red and scanning carries on.
class ScanQrScreen extends ConsumerStatefulWidget {
  const ScanQrScreen({super.key});

  @override
  ConsumerState<ScanQrScreen> createState() => _ScanQrScreenState();
}

enum _Phase { scanning, checking, confirm, approving, failed, done }

class _ScanQrScreenState extends ConsumerState<ScanQrScreen>
    with TickerProviderStateMixin {
  final _controller = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
    detectionSpeed: DetectionSpeed.noDuplicates,
  );
  late final _sweep = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 2200));
  late final _success = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1400));
  _Phase _phase = _Phase.scanning;
  String? _message;
  bool _torch = false;
  // The scanned code and where it came from, while the card asks.
  String? _id, _secret;
  _Origin? _origin;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _sweep.stop();
    } else if (!_sweep.isAnimating && _phase == _Phase.scanning) {
      _sweep.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _sweep.dispose();
    _success.dispose();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_phase != _Phase.scanning && _phase != _Phase.failed) return;
    final raw = capture.barcodes
        .map((b) => b.rawValue)
        .whereType<String>()
        .firstWhere((v) => v.startsWith('c360qr:'), orElse: () => '');
    if (raw.isEmpty) return;
    final parts = raw.split(':');
    if (parts.length != 3) {
      _fail('That is not a Converse360 sign-in code.');
      return;
    }
    HapticFeedback.mediumImpact();
    _sweep.stop();
    setState(() {
      _phase = _Phase.checking;
      _message = null;
      _id = parts[1];
      _secret = parts[2];
    });
    // Where was it started? Shown on the card before anything is approved.
    try {
      final j = await ref.read(apiProvider).request(
            'POST',
            '/auth/qr/peek',
            body: {'id': parts[1], 'secret': parts[2]},
          );
      if (!mounted) return;
      setState(() {
        _origin = _Origin.fromJson(j is Map<String, dynamic> ? j : const {});
        _phase = _Phase.confirm;
      });
    } on ApiException catch (e) {
      _fail(e.message);
    } catch (_) {
      _fail('Could not reach the server.');
    }
  }

  Future<void> _allow() async {
    final id = _id, secret = _secret;
    if (id == null || secret == null) return;
    setState(() => _phase = _Phase.approving);
    try {
      await ref
          .read(apiProvider)
          .request('POST', '/auth/qr/approve', body: {'id': id, 'secret': secret});
      if (!mounted) return;
      HapticFeedback.heavyImpact();
      await _controller.stop();
      setState(() => _phase = _Phase.done);
      _success.forward(from: 0);
    } on ApiException catch (e) {
      _fail(e.message);
    } catch (_) {
      _fail('Could not reach the server.');
    }
  }

  /// Deny: nothing is approved; the web QR simply expires. Back to scanning.
  void _deny() {
    HapticFeedback.selectionClick();
    setState(() {
      _phase = _Phase.scanning;
      _id = _secret = null;
      _origin = null;
    });
    if (!MediaQuery.disableAnimationsOf(context)) {
      _sweep.repeat(reverse: true);
    }
  }

  void _fail(String message) {
    if (!mounted) return;
    HapticFeedback.vibrate();
    setState(() {
      _phase = _Phase.failed;
      _message = message;
      _id = _secret = null;
      _origin = null;
    });
    if (!MediaQuery.disableAnimationsOf(context)) {
      _sweep.repeat(reverse: true);
    }
  }

  Future<void> _toggleTorch() async {
    await _controller.toggleTorch();
    if (mounted) setState(() => _torch = !_torch);
  }

  @override
  Widget build(BuildContext context) {
    final done = _phase == _Phase.done;
    return Scaffold(
      backgroundColor: done ? Colors.transparent : Colors.black,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        // White title on the camera: the theme's dark title colour vanished
        // there. The light success page uses the normal colours.
        title: Text('Sign in on web',
            style: TextStyle(
                color: done ? C.fg : Colors.white,
                fontSize: 19,
                fontWeight: FontWeight.w600)),
        foregroundColor: done ? C.fg : Colors.white,
        backgroundColor: Colors.transparent,
        systemOverlayStyle: done
            ? (C.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
            : SystemUiOverlayStyle.light,
      ),
      body: AnimatedSwitcher(
        duration: const Duration(milliseconds: 450),
        child: done ? _successView() : _scannerView(),
      ),
    );
  }

  Widget _scannerView() {
    final frameColor = switch (_phase) {
      _Phase.failed => C.bad,
      _Phase.checking ||
      _Phase.confirm ||
      _Phase.approving => const Color(0xFF34C795),
      _ => Colors.white,
    };
    final asking = _phase == _Phase.confirm || _phase == _Phase.approving;
    return LayoutBuilder(
      key: const ValueKey('scan'),
      builder: (context, box) {
        final side = math.min(box.maxWidth * 0.72, 300.0);
        final window = Rect.fromCenter(
          center: Offset(box.maxWidth / 2, box.maxHeight * 0.44),
          width: side,
          height: side,
        );
        return Stack(
          fit: StackFit.expand,
          children: [
            MobileScanner(
              controller: _controller,
              onDetect: _onDetect,
              errorBuilder: (context, error) => Container(
                color: Colors.black,
                alignment: Alignment.center,
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Camera unavailable (${error.errorCode.name}). Allow camera access in Settings.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70),
                ),
              ),
            ),
            // Dim everything but the window.
            IgnorePointer(
              child: CustomPaint(painter: _OverlayPainter(window)),
            ),
            // While the card asks, the whole camera dims and the frame
            // fades out, so the card is the only thing to look at.
            IgnorePointer(
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 300),
                opacity: asking ? 1 : 0,
                child: const ColoredBox(color: Color(0x99000000)),
              ),
            ),
            // Corners + sweeping line, recoloured by phase.
            Positioned.fromRect(
              rect: window,
              child: IgnorePointer(
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 300),
                  opacity: asking ? 0 : 1,
                  child: AnimatedBuilder(
                  animation: _sweep,
                  builder: (_, _) => CustomPaint(
                    painter: _FramePainter(
                      color: frameColor,
                      t: _sweep.value,
                      showLine: _phase == _Phase.scanning ||
                          _phase == _Phase.failed,
                    ),
                  ),
                ),
                ),
              ),
            ),
            // Status pill under the window.
            if (!asking)
            Positioned(
              left: 24,
              right: 24,
              top: window.bottom + 28,
              child: Center(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 250),
                  child: _statusPill(),
                ),
              ),
            ),
            // Instructions + torch at the bottom.
            if (!asking)
            Positioned(
              left: 24,
              right: 24,
              bottom: 24 + MediaQuery.paddingOf(context).bottom,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 18,
                children: [
                  _RoundButton(
                    icon: _torch
                        ? Icons.flashlight_off_rounded
                        : Icons.flashlight_on_rounded,
                    label: _torch ? 'Torch off' : 'Torch on',
                    onTap: _toggleTorch,
                  ),
                  const Text(
                    'Open the web login page, choose "Sign in with phone", and point the camera at the code.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        color: Colors.white70, fontSize: 13.5, height: 1.45),
                  ),
                ],
              ),
            ),
            // The Allow / Deny card slides up from the bottom.
            AnimatedPositioned(
              duration: const Duration(milliseconds: 380),
              curve: Curves.easeOutCubic,
              left: 0,
              right: 0,
              bottom: asking ? 0 : -460,
              child: _ConfirmCard(
                origin: _origin,
                email: ref.read(authProvider).email,
                approving: _phase == _Phase.approving,
                onAllow: _allow,
                onDeny: _deny,
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _statusPill() {
    final (key, icon, text, color) = switch (_phase) {
      _Phase.checking ||
      _Phase.approving => ('a', null, 'Checking the code…', const Color(0xFF34C795)),
      _Phase.failed => (
          'f',
          Icons.error_outline_rounded,
          _message ?? 'Try again',
          C.bad,
        ),
      _ => (
          's',
          Icons.qr_code_scanner_rounded,
          'Align the QR code inside the frame',
          Colors.white,
        ),
    };
    return Container(
      key: ValueKey(key + text),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 10,
        children: [
          if (_phase == _Phase.checking || _phase == _Phase.approving)
            AppLoader(color: color, size: 6)
          else
            Icon(icon, color: color, size: 18),
          Flexible(
            child: Text(text,
                textAlign: TextAlign.center,
                style: TextStyle(
                    color: color, fontSize: 13.5, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }

  Widget _successView() {
    final still = MediaQuery.disableAnimationsOf(context);
    final o = _origin;
    return Container(
      key: const ValueKey('done'),
      decoration: BoxDecoration(gradient: kPageGradient),
      child: SafeArea(
        child: AnimatedBuilder(
          animation: _success,
          builder: (context, _) {
            final t = still ? 1.0 : _success.value;
            final pop = Curves.elasticOut
                .transform((t / 0.6).clamp(0.0, 1.0).toDouble());
            final fade = Curves.easeOut
                .transform(((t - 0.35) / 0.4).clamp(0.0, 1.0).toDouble());
            return Padding(
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
              child: Column(
                children: [
                  const Spacer(flex: 2),
                  SizedBox(
                    width: 200,
                    height: 200,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        // Rings rippling out of the badge.
                        for (var i = 0; i < 3; i++)
                          Builder(builder: (_) {
                            final r = ((t - i * 0.15) / 0.8)
                                .clamp(0.0, 1.0)
                                .toDouble();
                            return Opacity(
                              opacity: (1 - r) * 0.7,
                              child: Container(
                                width: 96 + 104 * r,
                                height: 96 + 104 * r,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  border:
                                      Border.all(color: C.accent, width: 2),
                                ),
                              ),
                            );
                          }),
                        Transform.scale(
                          scale: pop,
                          child: Container(
                            width: 96,
                            height: 96,
                            decoration: BoxDecoration(
                              gradient: kBrandGradient,
                              shape: BoxShape.circle,
                              boxShadow: [
                                BoxShadow(
                                  color: C.accent.withValues(alpha: 0.35),
                                  blurRadius: 24,
                                  offset: const Offset(0, 10),
                                ),
                              ],
                            ),
                            child: CustomPaint(
                              painter: _CheckPainter(
                                progress: ((t - 0.2) / 0.4)
                                    .clamp(0.0, 1.0)
                                    .toDouble(),
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  Opacity(
                    opacity: fade,
                    child: Transform.translate(
                      offset: Offset(0, 16 * (1 - fade)),
                      child: Column(
                        spacing: 8,
                        children: [
                          Text("You're signed in on web",
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                  color: C.fg,
                                  fontSize: 22,
                                  fontWeight: FontWeight.w700)),
                          Text('The browser is opening your dashboard now.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: C.muted, fontSize: 14.5)),
                          const SizedBox(height: 14),
                          Container(
                            decoration: cardDecoration(radius: 20),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 6),
                            child: Column(children: [
                              _InfoRow(
                                icon: Icons.laptop_mac_rounded,
                                label: 'Device',
                                value: o?.device ?? 'Web browser',
                              ),
                              const Divider(height: 1),
                              _InfoRow(
                                icon: Icons.schedule_rounded,
                                label: 'Signed in',
                                value: 'Just now',
                              ),
                            ]),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const Spacer(flex: 3),
                  Opacity(
                    opacity: fade,
                    child: GradientButton(
                      label: 'Done',
                      onPressed: () => context.canPop()
                          ? context.pop()
                          : context.go('/'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Opacity(
                    opacity: fade,
                    child: Text(
                      'Not you? Sign out of that browser from the web '
                      'dashboard, then change your password.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: C.muted, fontSize: 12),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Who started the QR, as `peek` reports it.
class _Origin {
  const _Origin({this.ip, this.userAgent, this.startedAt});
  final String? ip;
  final String? userAgent;
  final DateTime? startedAt;

  factory _Origin.fromJson(Map<String, dynamic> j) => _Origin(
        // "::ffff:1.2.3.4" is an IPv4 address in IPv6 notation; show the
        // address a person would recognise.
        ip: (j['ip'] as String?)?.replaceFirst(RegExp(r'^::ffff:'), ''),
        userAgent: j['userAgent'] as String?,
        startedAt: j['startedAt'] is num
            ? DateTime.fromMillisecondsSinceEpoch(
                (j['startedAt'] as num).toInt())
            : null,
      );

  /// "Chrome on Windows" from the user-agent; a plain fallback otherwise.
  String get device {
    final ua = userAgent ?? '';
    if (ua.isEmpty) return 'Web browser';
    final browser = ua.contains('Edg/')
        ? 'Edge'
        : ua.contains('OPR/')
            ? 'Opera'
            : ua.contains('Firefox/')
                ? 'Firefox'
                : ua.contains('Chrome/')
                    ? 'Chrome'
                    : ua.contains('Safari/')
                        ? 'Safari'
                        : 'A browser';
    final os = ua.contains('Windows')
        ? 'Windows'
        : ua.contains('Android')
            ? 'Android'
            : (ua.contains('iPhone') || ua.contains('iPad'))
                ? 'iOS'
                : ua.contains('Mac OS')
                    ? 'Mac'
                    : ua.contains('Linux')
                        ? 'Linux'
                        : null;
    return os == null ? browser : '$browser on $os';
  }

  /// Seconds until the web QR expires (the API keeps it for 120 s).
  int secondsLeft() {
    final t = startedAt;
    if (t == null) return 120;
    return (120 - DateTime.now().difference(t).inSeconds).clamp(0, 120);
  }

  String get when {
    final t = startedAt;
    if (t == null) return 'Just now';
    final s = DateTime.now().difference(t).inSeconds;
    if (s < 10) return 'Just now';
    if (s < 60) return '$s seconds ago';
    final m = s ~/ 60;
    return m == 1 ? '1 minute ago' : '$m minutes ago';
  }
}

/// The bottom card that asks before signing the web in: phone → laptop
/// header with a live connector, who and where, a countdown to the code's
/// expiry, a soft warning, and Deny / Allow.
class _ConfirmCard extends StatefulWidget {
  const _ConfirmCard({
    required this.origin,
    required this.email,
    required this.approving,
    required this.onAllow,
    required this.onDeny,
  });
  final _Origin? origin;
  final String? email;
  final bool approving;
  final VoidCallback onAllow;
  final VoidCallback onDeny;

  @override
  State<_ConfirmCard> createState() => _ConfirmCardState();
}

class _ConfirmCardState extends State<_ConfirmCard>
    with SingleTickerProviderStateMixin {
  late final _flow = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1400));
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    // Re-render once a second for the countdown.
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _flow.stop();
    } else if (!_flow.isAnimating) {
      _flow.repeat();
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    _flow.dispose();
    super.dispose();
  }

  Widget _device(IconData icon, String label, {bool filled = false}) => Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          Container(
            width: 58,
            height: 58,
            decoration: BoxDecoration(
              gradient: filled ? kBrandGradient : null,
              color: filled ? null : C.accentSoft,
              borderRadius: BorderRadius.circular(18),
              boxShadow: filled
                  ? [
                      BoxShadow(
                        color: C.accent.withValues(alpha: 0.3),
                        blurRadius: 14,
                        offset: const Offset(0, 6),
                      ),
                    ]
                  : null,
            ),
            child: Icon(icon,
                color: filled ? Colors.white : C.accent, size: 28),
          ),
          Text(label, style: TextStyle(color: C.muted, fontSize: 12)),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final o = widget.origin;
    final left = o?.secondsLeft() ?? 120;
    final mm = left ~/ 60, ss = (left % 60).toString().padLeft(2, '0');
    final urgent = left <= 30;
    return Container(
      decoration: BoxDecoration(
        color: C.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.3),
            blurRadius: 30,
            offset: const Offset(0, -8),
          ),
        ],
      ),
      padding: EdgeInsets.fromLTRB(
          22, 10, 22, 18 + MediaQuery.paddingOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: C.line,
                borderRadius: BorderRadius.circular(99),
              ),
            ),
          ),
          const SizedBox(height: 18),
          // Phone ── • • • ──> Laptop
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _device(Icons.smartphone_rounded, 'This phone'),
              SizedBox(
                width: 96,
                height: 58,
                child: AnimatedBuilder(
                  animation: _flow,
                  builder: (_, _) => CustomPaint(
                    painter: _ConnectorPainter(
                        t: _flow.value, color: C.accent, track: C.line),
                  ),
                ),
              ),
              _device(Icons.laptop_mac_rounded, 'Web browser', filled: true),
            ],
          ),
          const SizedBox(height: 16),
          Text('Sign in on web?',
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: 21, fontWeight: FontWeight.w700, color: C.fg)),
          const SizedBox(height: 8),
          Center(
            child: Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: C.surface2,
                borderRadius: BorderRadius.circular(99),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [
                Icon(Icons.person_rounded, size: 15, color: C.muted),
                Flexible(
                  child: Text(widget.email ?? 'This account',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: C.fg,
                          fontSize: 13,
                          fontWeight: FontWeight.w600)),
                ),
              ]),
            ),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
            decoration: BoxDecoration(
              border: Border.all(color: C.line),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Column(children: [
              _InfoRow(
                icon: Icons.language_rounded,
                label: 'Browser',
                value: o?.device ?? 'Web browser',
              ),
              if (o?.ip != null) ...[
                Divider(height: 1, color: C.line),
                _InfoRow(
                    icon: Icons.location_on_outlined,
                    label: 'IP address',
                    value: o!.ip!),
              ],
              Divider(height: 1, color: C.line),
              _InfoRow(
                icon: Icons.timer_outlined,
                label: 'Code expires in',
                value: left == 0 ? 'Expired' : '$mm:$ss',
                valueColor: urgent ? C.bad : null,
              ),
            ]),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: C.warnSoft,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 10,
              children: [
                Icon(Icons.shield_outlined, size: 19, color: C.warn),
                Expanded(
                  child: Text(
                    "Only allow if you just started this on your own "
                    "computer. That browser gets full access to your account.",
                    style: TextStyle(color: C.warn, fontSize: 12.5, height: 1.4),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          Row(spacing: 10, children: [
            Expanded(
              child: OutlinedButton(
                onPressed: widget.approving ? null : widget.onDeny,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(kHit + 8),
                  foregroundColor: C.fg,
                  side: BorderSide(color: C.line, width: 1.4),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                ),
                child: const Text('Deny',
                    style:
                        TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
              ),
            ),
            Expanded(
              flex: 2,
              child: GradientButton(
                label: 'Allow sign-in',
                icon: Icons.verified_user_rounded,
                loading: widget.approving,
                onPressed: left == 0 ? null : widget.onAllow,
              ),
            ),
          ]),
        ],
      ),
    );
  }
}

/// A dashed line with dots travelling phone → browser.
class _ConnectorPainter extends CustomPainter {
  _ConnectorPainter({required this.t, required this.color, required this.track});
  final double t;
  final Color color;
  final Color track;
  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2 - 8;
    const pad = 8.0;
    final dash = Paint()
      ..color = track
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    for (var x = pad; x < size.width - pad; x += 8) {
      canvas.drawLine(Offset(x, y), Offset(x + 3, y), dash);
    }
    for (var i = 0; i < 3; i++) {
      final p = (t + i / 3) % 1.0;
      final x = pad + (size.width - pad * 2) * p;
      final a = math.sin(p * math.pi);
      canvas.drawCircle(
          Offset(x, y), 3.5, Paint()..color = color.withValues(alpha: a));
    }
  }

  @override
  bool shouldRepaint(_ConnectorPainter old) => old.t != t;
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.icon,
    required this.label,
    required this.value,
    this.valueColor,
  });
  final IconData icon;
  final String label;
  final String value;
  final Color? valueColor;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 11),
        child: Row(spacing: 12, children: [
          Icon(icon, size: 19, color: C.accent),
          Text(label, style: TextStyle(color: C.muted, fontSize: 14)),
          Expanded(
            child: Text(value,
                textAlign: TextAlign.right,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    color: valueColor ?? C.fg,
                    fontSize: 14,
                    fontWeight: FontWeight.w600)),
          ),
        ]),
      );
}

/// Black at 60% everywhere except a rounded window.
class _OverlayPainter extends CustomPainter {
  _OverlayPainter(this.window);
  final Rect window;
  @override
  void paint(Canvas canvas, Size size) {
    final path = Path.combine(
      PathOperation.difference,
      Path()..addRect(Offset.zero & size),
      Path()
        ..addRRect(RRect.fromRectAndRadius(window, const Radius.circular(28))),
    );
    canvas.drawPath(path, Paint()..color = Colors.black.withValues(alpha: 0.6));
  }

  @override
  bool shouldRepaint(_OverlayPainter old) => old.window != window;
}

/// Rounded corner brackets and, while scanning, a glowing line sweeping
/// top to bottom ([t] 0→1) with a fading trail.
class _FramePainter extends CustomPainter {
  _FramePainter({required this.color, required this.t, required this.showLine});
  final Color color;
  final double t;
  final bool showLine;

  @override
  void paint(Canvas canvas, Size size) {
    const r = 28.0, len = 44.0, w = 5.0;
    final corner = Paint()
      ..color = color
      ..strokeWidth = w
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final glow = Paint()
      ..color = color.withValues(alpha: 0.35)
      ..strokeWidth = w + 6
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6);
    final s = size;
    final paths = [
      Path()
        ..moveTo(0, len)
        ..lineTo(0, r)
        ..arcToPoint(const Offset(r, 0), radius: const Radius.circular(r))
        ..lineTo(len, 0),
      Path()
        ..moveTo(s.width - len, 0)
        ..lineTo(s.width - r, 0)
        ..arcToPoint(Offset(s.width, r), radius: const Radius.circular(r))
        ..lineTo(s.width, len),
      Path()
        ..moveTo(s.width, s.height - len)
        ..lineTo(s.width, s.height - r)
        ..arcToPoint(Offset(s.width - r, s.height),
            radius: const Radius.circular(r))
        ..lineTo(s.width - len, s.height),
      Path()
        ..moveTo(len, s.height)
        ..lineTo(r, s.height)
        ..arcToPoint(Offset(0, s.height - r), radius: const Radius.circular(r))
        ..lineTo(0, s.height - len),
    ];
    for (final p in paths) {
      canvas.drawPath(p, glow);
      canvas.drawPath(p, corner);
    }
    if (!showLine) return;
    // Keep the line and its trail INSIDE the window: near the top, the
    // trail otherwise glowed above the frame.
    canvas.clipRRect(RRect.fromRectAndRadius(
        Offset.zero & s, const Radius.circular(r)));
    const accent = Color(0xFF34C795);
    final y = 14 + (s.height - 28) * Curves.easeInOut.transform(t);
    // Trail: a soft gradient band behind the line.
    final trail = Rect.fromLTRB(16, y - 60, s.width - 16, y);
    canvas.drawRect(
      trail,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [accent.withValues(alpha: 0), accent.withValues(alpha: 0.28)],
        ).createShader(trail),
    );
    final line = Rect.fromLTRB(16, y - 1.5, s.width - 16, y + 1.5);
    canvas.drawRRect(
      RRect.fromRectAndRadius(line.inflate(3), const Radius.circular(4)),
      Paint()
        ..color = accent.withValues(alpha: 0.5)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(line, const Radius.circular(2)),
      Paint()
        ..shader = const LinearGradient(colors: [
          Color(0x0034C795),
          accent,
          Colors.white,
          accent,
          Color(0x0034C795),
        ]).createShader(line),
    );
  }

  @override
  bool shouldRepaint(_FramePainter old) =>
      old.t != t || old.color != color || old.showLine != showLine;
}

/// A check mark drawn stroke by stroke as [progress] goes 0→1.
class _CheckPainter extends CustomPainter {
  _CheckPainter({required this.progress, required this.color});
  final double progress;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0) return;
    final path = Path()
      ..moveTo(size.width * 0.28, size.height * 0.52)
      ..lineTo(size.width * 0.44, size.height * 0.67)
      ..lineTo(size.width * 0.73, size.height * 0.36);
    final metric = path.computeMetrics().first;
    canvas.drawPath(
      metric.extractPath(0, metric.length * progress),
      Paint()
        ..color = color
        ..strokeWidth = 9
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_CheckPainter old) => old.progress != progress;
}

/// Frosted round button with a caption (the torch).
class _RoundButton extends StatelessWidget {
  const _RoundButton(
      {required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 6,
          children: [
            Material(
              color: Colors.white.withValues(alpha: 0.16),
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: onTap,
                child: SizedBox(
                  width: 56,
                  height: 56,
                  child: Icon(icon, color: Colors.white, size: 26),
                ),
              ),
            ),
            Text(label,
                style: const TextStyle(color: Colors.white70, fontSize: 12)),
          ],
        ),
      );
}
