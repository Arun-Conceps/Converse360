import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/theme.dart';
import '../state/access.dart';

/// Set by the sign-in screen when a password sign-in succeeds; Home shows
/// the "Successful!" sheet once and clears it. A restored session (app
/// reopened) never sets it, so the sheet does not greet people every launch.
class JustSignedIn extends Notifier<bool> {
  @override
  bool build() => false;
  void set(bool v) => state = v;
}

final justSignedInProvider = NotifierProvider<JustSignedIn, bool>(
  JustSignedIn.new,
);

/// First name from the profile metadata, else the email's local part.
String greetingName() {
  final u = Supabase.instance.client.auth.currentUser;
  final full = '${u?.userMetadata?['full_name'] ?? ''}'.trim();
  if (full.isNotEmpty) return full.split(RegExp(r'\s+')).first;
  final email = u?.email ?? '';
  return email.contains('@') ? email.split('@').first : 'there';
}

Future<void> showSignInSuccess(BuildContext context, RoleView? view) {
  HapticFeedback.lightImpact();
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    backgroundColor: C.surface,
    showDragHandle: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
    ),
    builder: (_) => _SuccessSheet(name: greetingName(), view: view),
  );
}

class _SuccessSheet extends StatefulWidget {
  const _SuccessSheet({required this.name, required this.view});
  final String name;
  final RoleView? view;
  @override
  State<_SuccessSheet> createState() => _SuccessSheetState();
}

class _SuccessSheetState extends State<_SuccessSheet>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..forward();

  // No button: the sheet closes itself after a moment (or on a tap/swipe).
  @override
  void initState() {
    super.initState();
    Future.delayed(const Duration(milliseconds: 2200), () {
      if (mounted) Navigator.of(context).maybePop();
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pop = CurvedAnimation(parent: _c, curve: Curves.elasticOut);
    final burst = CurvedAnimation(parent: _c, curve: Curves.easeOutCubic);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: 120,
              child: AnimatedBuilder(
                animation: _c,
                builder: (_, _) => CustomPaint(
                  painter: _Confetti(burst.value),
                  child: Center(
                    child: Transform.scale(
                      scale: 0.4 + 0.6 * pop.value,
                      child: Container(
                        width: 92,
                        height: 92,
                        alignment: Alignment.center,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          color: Color(0xFFE3F8EA),
                        ),
                        child: Container(
                          width: 70,
                          height: 70,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: const Color(0xFF16A34A),
                            boxShadow: [
                              BoxShadow(
                                color: const Color(0xFF16A34A)
                                    .withValues(alpha: 0.35),
                                blurRadius: 18,
                                spreadRadius: 2,
                              ),
                            ],
                          ),
                          child: const Icon(
                            Icons.check_rounded,
                            color: Colors.white,
                            size: 40,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Successful!',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w700,
                color: C.fg,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Welcome back, ${widget.name}.\n${widget.view == null ? 'You are signed in and ready to go.' : 'You are signed in to ${widget.view!.label} and ready to go.'}',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14.5,
                height: 1.45,
                color: C.muted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Little dots and dashes thrown outwards from the tick.
class _Confetti extends CustomPainter {
  _Confetti(this.t);
  final double t;
  static const _colors = [
    Color(0xFF93C5FD),
    Color(0xFF86EFAC),
    Color(0xFFFCA5A5),
    Color(0xFFC4B5FD),
    Color(0xFFFCD34D),
    Color(0xFF5EEAD4),
  ];
  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final rnd = math.Random(7);
    for (var i = 0; i < 22; i++) {
      final angle = rnd.nextDouble() * math.pi * 2;
      final dist = (54 + rnd.nextDouble() * 60) * t;
      final p =
          c + Offset(math.cos(angle) * dist, math.sin(angle) * dist * 0.62);
      final paint = Paint()
        ..color = _colors[i % _colors.length].withValues(alpha: t.clamp(0, 1))
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 3;
      if (i.isEven) {
        canvas.drawCircle(p, 3, paint);
      } else {
        final r = rnd.nextDouble() * math.pi;
        canvas.drawLine(p, p + Offset(math.cos(r) * 8, math.sin(r) * 8), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_Confetti old) => old.t != t;
}

/// Home calls this from build; shows the sheet once after a sign-in.
void maybeShowSignInSuccess(BuildContext context, WidgetRef ref) {
  if (!ref.read(justSignedInProvider)) return;
  // The flag is cleared AFTER the frame: writing a provider during build
  // throws ("Tried to modify a provider while the widget tree was
  // building") and took Home down right after every sign-in. A second build
  // before the frame schedules a second callback, which finds the flag
  // already cleared and does nothing, so the sheet still shows once.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!ref.read(justSignedInProvider)) return;
    ref.read(justSignedInProvider.notifier).set(false);
    if (context.mounted) {
      // Name the role only once the server has said which it is.
      showSignInSuccess(
        context,
        ref.read(accessProvider).hasValue ? ref.read(roleViewProvider) : null,
      );
    }
  });
}
