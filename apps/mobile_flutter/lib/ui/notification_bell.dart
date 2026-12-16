import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/theme.dart';
import '../state/data_more.dart';

/// The notifications bell, top-right on every tab screen: a black bell in a
/// white tile, with a green count of unread assignments and @mentions.
class NotificationBell extends ConsumerWidget {
  const NotificationBell({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count =
        ref.watch(notificationsProvider).value?.where((n) => n.unread).length ??
        0;
    return _Bell(count: count, onTap: () => context.push('/notifications'));
  }
}

/// AppBar actions for a tab screen: the bell plus the right-hand margin.
const List<Widget> bellActions = [NotificationBell(), SizedBox(width: 14)];

/// While anything is unread the bell rings: a short swing when the count
/// first appears or goes UP, then again every [_every] so it keeps asking
/// for attention without moving all the time. Still under reduced motion.
class _Bell extends StatefulWidget {
  const _Bell({required this.count, required this.onTap});
  final int count;
  final VoidCallback onTap;
  @override
  State<_Bell> createState() => _BellState();
}

class _BellState extends State<_Bell> with SingleTickerProviderStateMixin {
  static const _every = Duration(seconds: 8);
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );
  Timer? _timer;

  bool get _still => MediaQuery.disableAnimationsOf(context);

  void _ring() {
    if (!mounted || widget.count == 0 || _still) return;
    _c.forward(from: 0);
  }

  void _sync() {
    _timer?.cancel();
    _timer = null;
    if (widget.count > 0) {
      _timer = Timer.periodic(_every, (_) => _ring());
    }
  }

  @override
  void initState() {
    super.initState();
    _sync();
    WidgetsBinding.instance.addPostFrameCallback((_) => _ring());
  }

  @override
  void didUpdateWidget(_Bell old) {
    super.didUpdateWidget(old);
    if ((widget.count > 0) != (old.count > 0)) _sync();
    if (widget.count > old.count) _ring();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.count;
    // A damped swing: up to ~16 degrees, five back-and-forths, settling.
    final icon = AnimatedBuilder(
      animation: _c,
      builder: (_, child) {
        final t = _c.value;
        final angle = math.sin(t * math.pi * 10) * (1 - t) * 0.28;
        return Transform.rotate(
          angle: angle,
          alignment: const Alignment(0, -0.8),
          child: child,
        );
      },
      child: Icon(
        count > 0
            ? Icons.notifications_active_outlined
            : Icons.notifications_none_rounded,
        color: C.fg,
        size: 25,
      ),
    );
    return Semantics(
      button: true,
      label: count > 0 ? 'Notifications, $count unread' : 'Notifications',
      child: InkWell(
        onTap: widget.onTap,
        borderRadius: BorderRadius.circular(16),
        child: SizedBox(
          width: 46,
          height: 46,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Container(
                decoration: BoxDecoration(
                  color: C.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: C.border),
                ),
                child: Center(child: icon),
              ),
              if (count > 0)
                Positioned(
                  top: -3,
                  right: -3,
                  child: Container(
                    constraints: const BoxConstraints(
                      minWidth: 20,
                      minHeight: 20,
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: C.accent,
                      borderRadius: BorderRadius.circular(99),
                      border: Border.all(color: Colors.white, width: 2),
                    ),
                    child: Text(
                      count > 99 ? '99+' : '$count',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
