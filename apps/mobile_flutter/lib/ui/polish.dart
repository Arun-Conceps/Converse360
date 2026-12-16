import 'package:flutter/material.dart';

import '../core/theme.dart';

/// Shared visual primitives: the loader, the shaded (gradient) button and the
/// confirm dialog. One copy each, so every screen loads, confirms and calls
/// to action the same way.

/// Gradient for a destructive action (Discard, Remove, Delete).
LinearGradient get kDangerGradient => LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: C.dark
          ? const [Color(0xFFE5736B), Color(0xFFF2867E)]
          : const [Color(0xFFB3261E), Color(0xFFD9473E)],
    );

/// Three dots that rise in turn: the app's loading indicator. Replaces the
/// bare spinner. Holds still (all dots shown) under reduced motion.
class AppLoader extends StatefulWidget {
  const AppLoader({super.key, this.label, this.color, this.size = 9});

  /// Optional line under the dots ("Loading campaigns…").
  final String? label;

  /// Dot colour; the accent by default (white on a filled button).
  final Color? color;
  final double size;

  @override
  State<AppLoader> createState() => _AppLoaderState();
}

class _AppLoaderState extends State<AppLoader>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1100));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? C.accent;
    final s = widget.size;
    final dots = AnimatedBuilder(
      animation: _c,
      builder: (_, _) => Row(
        mainAxisSize: MainAxisSize.min,
        spacing: s * 0.7,
        children: [
          for (var i = 0; i < 3; i++)
            Builder(builder: (_) {
              // Each dot peaks a third of a cycle after the previous one.
              final t = (_c.value - i * 0.18) % 1.0;
              final k = t < 0.5 ? (t * 2) : (2 - t * 2); // 0→1→0
              final lift = Curves.easeInOut.transform(k);
              return Transform.translate(
                offset: Offset(0, -s * 0.8 * lift),
                child: Container(
                  width: s,
                  height: s,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.35 + 0.65 * lift),
                    shape: BoxShape.circle,
                  ),
                ),
              );
            }),
        ],
      ),
    );
    return Semantics(
      label: widget.label ?? 'Loading',
      liveRegion: true,
      child: ExcludeSemantics(
        child: widget.label == null
            ? Padding(padding: EdgeInsets.only(top: s), child: dots)
            : Column(mainAxisSize: MainAxisSize.min, spacing: 12, children: [
                Padding(padding: EdgeInsets.only(top: s), child: dots),
                Text(widget.label!,
                    style: TextStyle(color: C.muted, fontSize: 13)),
              ]),
      ),
    );
  }
}

/// A full-area loading state: [AppLoader] centred with an optional label.
class LoadingView extends StatelessWidget {
  const LoadingView({super.key, this.label});
  final String? label;
  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: AppLoader(label: label),
        ),
      );
}

/// The shaded call-to-action button: brand gradient (or [kDangerGradient]
/// when [danger]), white label, soft coloured shadow. While [loading] it
/// KEEPS its colour and shows white dots, instead of greying out like a
/// disabled button (which read as "broken"). Null [onPressed] = disabled.
class GradientButton extends StatelessWidget {
  const GradientButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.loading = false,
    this.danger = false,
    this.height = kHit + 8,
    this.radius = 14,
    this.expand = true,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool loading;
  final bool danger;
  final double height;
  final double radius;

  /// Full width (default) or as wide as its label.
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null && !loading;
    final gradient = danger ? kDangerGradient : kBrandGradient;
    final ink = danger ? C.bad : C.accent;
    final fg = C.dark && !danger ? C.onAccent : Colors.white;
    final child = loading
        ? AppLoader(color: fg, size: 7)
        : Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              if (icon != null) Icon(icon, size: 19, color: fg),
              Flexible(
                child: Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: fg,
                        fontSize: 15,
                        fontWeight: FontWeight.w600)),
              ),
            ],
          );
    return Semantics(
      button: true,
      enabled: enabled,
      label: loading ? '$label, working' : null,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 200),
        opacity: onPressed == null && !loading ? 0.45 : 1,
        child: Container(
          height: height,
          width: expand ? double.infinity : null,
          decoration: BoxDecoration(
            gradient: gradient,
            borderRadius: BorderRadius.circular(radius),
            boxShadow: [
              if (enabled)
                BoxShadow(
                  color: ink.withValues(alpha: 0.28),
                  blurRadius: 14,
                  offset: const Offset(0, 6),
                ),
            ],
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(radius),
              onTap: enabled ? onPressed : null,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18),
                // widthFactor 1 when not expanding: a bare Center fills
                // the available width even with expand: false.
                child: Center(widthFactor: expand ? null : 1, child: child),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The one confirm dialog: tinted icon circle, centred title and body, and
/// two full-width buttons with their OWN colours: [cancelLabel] outlined,
/// [action] shaded (red gradient when [danger]). Returns true only when the
/// action was pressed. [extra] adds content (e.g. a picker) above the
/// buttons and can rebuild itself through the given setter.
Future<bool> showConfirm(
  BuildContext context, {
  required IconData icon,
  required String title,
  required String action,
  String? body,
  String cancelLabel = 'Cancel',
  bool danger = false,
  Widget Function(StateSetter setLocal)? extra,
}) async {
  final tone = danger ? C.bad : C.accent;
  final soft = danger ? C.badSoft : C.accentSoft;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => Dialog(
        backgroundColor: C.surface,
        surfaceTintColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(22, 24, 22, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 56,
                  height: 56,
                  decoration:
                      BoxDecoration(color: soft, shape: BoxShape.circle),
                  child: Icon(icon, color: tone, size: 28),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 18.5,
                  height: 1.3,
                  fontWeight: FontWeight.w600,
                  color: C.fg,
                ),
              ),
              if (body != null) ...[
                const SizedBox(height: 8),
                Text(
                  body,
                  textAlign: TextAlign.center,
                  style:
                      TextStyle(color: C.muted, fontSize: 13.5, height: 1.45),
                ),
              ],
              if (extra != null) ...[
                const SizedBox(height: 14),
                extra(setLocal),
              ],
              const SizedBox(height: 20),
              Row(
                spacing: 10,
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(kHit + 4),
                        foregroundColor: C.fg,
                        side: BorderSide(color: C.line),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: Text(cancelLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                    ),
                  ),
                  Expanded(
                    child: GradientButton(
                      label: action,
                      danger: danger,
                      height: kHit + 4,
                      onPressed: () => Navigator.pop(ctx, true),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
  return ok ?? false;
}
