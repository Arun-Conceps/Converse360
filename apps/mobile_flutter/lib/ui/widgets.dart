import 'package:flutter/material.dart';

import '../core/inbox_logic.dart';
import '../core/models.dart';
import '../core/theme.dart';
import 'polish.dart';

/// Initials on a soft tint; with [channel], a small badge of where the
/// person reached us (WhatsApp, Instagram, website) sits on the corner.
class AppAvatar extends StatelessWidget {
  const AppAvatar(this.name, {super.key, this.size = 42, this.channel});
  final String name;
  final double size;
  final Channel? channel;
  @override
  Widget build(BuildContext context) {
    final face = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: C.accentSoft, shape: BoxShape.circle),
      child: Text(initials(name),
          style: TextStyle(
              color: C.accent,
              fontWeight: FontWeight.w600,
              fontSize: size * 0.33)),
    );
    if (channel == null) return face;
    final b = (size * 0.42).clamp(14.0, 34.0);
    return SizedBox(
      width: size,
      height: size,
      child: Stack(clipBehavior: Clip.none, children: [
        face,
        Positioned(
          right: -b * 0.12,
          bottom: -b * 0.12,
          child: Container(
            padding: const EdgeInsets.all(1.5),
            decoration: BoxDecoration(color: C.surface, shape: BoxShape.circle),
            child: ChannelLogo(channel!, size: b),
          ),
        ),
      ]),
    );
  }
}

/// The channel's own logo (web visitors get a globe).
class ChannelLogo extends StatelessWidget {
  const ChannelLogo(this.channel, {super.key, this.size = 18});
  final Channel channel;
  final double size;
  @override
  Widget build(BuildContext context) => Semantics(
        // Screen readers say where the contact came from, once.
        label: channelName(channel),
        image: true,
        excludeSemantics: true,
        child: switch (channel) {
          Channel.whatsapp => Image.asset('assets/channels/whatsapp.png',
              width: size, height: size),
          Channel.instagram => Image.asset('assets/channels/instagram.png',
              width: size, height: size),
          Channel.web => Container(
              width: size,
              height: size,
              decoration: const BoxDecoration(
                  color: Color(0xFF2563EB), shape: BoxShape.circle),
              child:
                  Icon(Icons.language, color: Colors.white, size: size * 0.66),
            ),
        },
      );
}

String channelName(Channel c) => switch (c) {
      Channel.whatsapp => 'WhatsApp',
      Channel.instagram => 'Instagram',
      Channel.web => 'Web chat',
    };

enum PillTone { plain, ok, warn, bad }

class Pill extends StatelessWidget {
  const Pill(this.text, {super.key, this.tone = PillTone.plain});
  final String text;
  final PillTone tone;
  @override
  Widget build(BuildContext context) {
    final (bg, fg) = switch (tone) {
      PillTone.plain => (C.surface2, C.muted),
      PillTone.ok => (C.accentSoft, C.accent),
      PillTone.warn => (C.warnSoft, C.warn),
      PillTone.bad => (C.badSoft, C.bad),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
      decoration:
          BoxDecoration(color: bg, borderRadius: BorderRadius.circular(99)),
      child: Text(text,
          style: TextStyle(color: fg, fontSize: 11, fontWeight: FontWeight.w600)),
    );
  }
}

class AppButton extends StatelessWidget {
  const AppButton(this.label,
      {super.key,
      required this.onPressed,
      this.primary = false,
      this.danger = false,
      this.loading = false});
  final String label;
  final VoidCallback? onPressed;
  final bool primary;
  final bool danger;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    // Primary = the shaded GradientButton, which keeps its colour and shows
    // dots while loading instead of greying out.
    if (primary) {
      return GradientButton(
          label: label,
          onPressed: onPressed,
          loading: loading,
          danger: danger,
          height: kHit,
          radius: 12);
    }
    final child = loading
        ? AppLoader(color: danger ? C.bad : C.accent, size: 6)
        : Text(label, style: const TextStyle(fontWeight: FontWeight.w600));
    final enabled = onPressed != null && !loading;
    final shape =
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(10));
    const size = Size.fromHeight(kHit);
    return OutlinedButton(
        onPressed: enabled ? onPressed : null,
        style: OutlinedButton.styleFrom(
            minimumSize: size,
            shape: shape,
            backgroundColor: C.surface,
            foregroundColor: danger ? C.bad : C.fg,
            side: BorderSide(color: C.line)),
        child: child);
  }
}

class BannerStrip extends StatelessWidget {
  const BannerStrip(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        color: C.warnSoft,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Text(text, style: TextStyle(color: C.warn, fontSize: 12.5)),
      );
}

class EmptyState extends StatelessWidget {
  const EmptyState(this.title, {super.key, this.hint});
  final String title;
  final String? hint;
  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(30),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
            if (hint != null) ...[
              const SizedBox(height: 6),
              Text(hint!,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: C.muted)),
            ],
          ]),
        ),
      );
}

/// Centered column used by the full-screen states (error, lapsed, splash).
class CenteredPage extends StatelessWidget {
  const CenteredPage({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 12,
                  children: children),
            ),
          ),
        ),
      );
}

/// A list's search box.
///
/// QA-02: this used to be a default TextField, which Android treats as an
/// autofill target. The sign-in form saves its credential through
/// `finishAutofillContext()`, so on a shared phone the autofill service and
/// the keyboard's learned words offered the PREVIOUS person's email in the
/// next person's Inbox search. A search box is never a credential field:
/// autofill is switched off (`autofillHints: null`), as are suggestions and
/// the keyboard's personalised learning, so nothing typed here is remembered
/// either.
///
/// QA-22: tapping outside releases focus, and screens unfocus before they
/// push a route, so returning from a chat does not re-focus this field and
/// pop the keyboard open.
class SearchField extends StatelessWidget {
  const SearchField(
      {super.key, required this.hint, required this.onChanged});
  final String hint;
  final ValueChanged<String> onChanged;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(10),
        // C2-16: a hint is not a name; TalkBack announced "edit box". A
        // Semantics wrapper (1.6.2) named a node ABOVE the field, so the
        // field itself was still an unnamed EditText. The label now IS the
        // field's name; it never floats, so it looks like the old hint.
        child: TextField(
          onChanged: onChanged,
          autofillHints: null,
          autocorrect: false,
          enableSuggestions: false,
          enableIMEPersonalizedLearning: false,
          keyboardType: TextInputType.text,
          textInputAction: TextInputAction.search,
          onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
          decoration: InputDecoration(
              labelText: hint,
              floatingLabelBehavior: FloatingLabelBehavior.never,
              labelStyle: Theme.of(context).inputDecorationTheme.hintStyle,
              isDense: true,
              prefixIcon: const Icon(Icons.search, size: 20)),
        ),
      );
}

/// One status chip for every list (broadcasts, templates, flows...). Single
/// brand colour, told apart by FILL and ICON rather than by hue:
///   done (sent / approved / active)        filled green, check
///   in progress (scheduled / pending ...)  green outline, clock
///   draft / unknown                        grey
///   failed / rejected                      red — the one exception, because
///                                          it needs someone to act on it.
class StatusChip extends StatelessWidget {
  const StatusChip(this.status, {super.key});
  final String status;

  @override
  Widget build(BuildContext context) {
    final s = status.toLowerCase();
    final (IconData icon, Color fg, Color bg, Color? border) = switch (s) {
      'sent' || 'approved' || 'active' || 'published' || 'delivered' =>
        (Icons.check_circle, Colors.white, C.accent, null),
      'scheduled' || 'pending' || 'queued' || 'sending' || 'in_review' ||
      'pending_approval' =>
        (Icons.schedule, C.accent, C.surface, C.accent),
      'failed' || 'rejected' || 'error' || 'cancelled' =>
        (Icons.error_outline, C.bad, C.badSoft, null),
      'paused' => (Icons.pause_circle_outline, C.warn, C.warnSoft, null),
      _ => (Icons.edit_note, C.muted, C.surface2, null),
    };
    final label = s.isEmpty ? '' : '${s[0].toUpperCase()}${s.substring(1).replaceAll('_', ' ')}';
    return Container(
      padding: const EdgeInsets.fromLTRB(7, 3, 9, 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(99),
        border: border == null ? null : Border.all(color: border),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, spacing: 4, children: [
        Icon(icon, size: 13, color: fg),
        Text(label,
            style: TextStyle(
                color: fg, fontSize: 11.5, fontWeight: FontWeight.w600)),
      ]),
    );
  }
}

/// Uppercase grey heading above a group, e.g. "NEEDS ATTENTION".
class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 22, 4, 10),
        child: Row(children: [
          Expanded(
            // Sentence case, dark and bold ("Quick actions"), not small grey
            // capitals: section titles should read as headings.
            child: Text(text,
                style: TextStyle(
                    color: C.fg,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2)),
          ),
          ?trailing,
        ]),
      );
}

/// White rounded card with a soft shadow — the surface every list sits on.
BoxDecoration cardDecoration({double radius = 18}) => BoxDecoration(
      color: C.surface,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: C.border),
      boxShadow: [
        BoxShadow(
            color: const Color(0xFF1B3A6B).withValues(alpha: 0.06),
            blurRadius: 18,
            offset: const Offset(0, 6)),
      ],
    );

/// Round tinted icon tile used at the start of list rows.
class IconTile extends StatelessWidget {
  const IconTile(this.icon, {super.key, this.size = 42, this.filled = false});
  final IconData icon;
  final double size;
  final bool filled;
  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
            color: filled ? C.accent : C.accentSoft,
            borderRadius: BorderRadius.circular(size * 0.29)),
        child: Icon(icon,
            size: size * 0.52, color: filled ? Colors.white : C.accent),
      );
}

/// THE way to open a bottom sheet from a tab screen.
/// - useRootNavigator: a tab's own navigator sits under the floating nav bar,
///   so a sheet opened there is drawn BEHIND it.
/// - Scrolls, capped at 85% of the screen: content taller than the default
///   9/16 cap otherwise overflows (the yellow-black stripe).
/// - Never wider than [kMaxContentWidth] on a tablet or landscape.
Future<T?> showAppSheet<T>(BuildContext context,
        {required WidgetBuilder builder}) =>
    showModalBottomSheet<T>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: C.surface,
      constraints: BoxConstraints(
        maxWidth: kMaxContentWidth,
        maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      ),
      // The keyboard inset is applied HERE, once, so every sheet with a text
      // field rises above the keyboard (the Invite sheet's field vanished
      // under it). Sheets must not add viewInsets themselves.
      builder: (ctx) => Padding(
        padding:
            EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: builder(ctx),
          ),
        ),
      ),
    );

/// Content never stretches past this on tablets / landscape; it centres.
const double kMaxContentWidth = 640;

/// Centres [child] and caps its width at [kMaxContentWidth]. On a phone it
/// does nothing; on a tablet it keeps lines and cards a readable size.
class MaxWidth extends StatelessWidget {
  const MaxWidth({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: kMaxContentWidth),
          child: child,
        ),
      );
}

/// Lays children out in [columns] equal columns, dropping to one column when
/// each would be narrower than [minItemWidth] (small phones, large text).
/// Boxes in a row are even in height; a short last row spans the width.
class ResponsiveGrid extends StatelessWidget {
  const ResponsiveGrid({
    super.key,
    required this.children,
    this.columns = 2,
    this.minItemWidth = 140,
    this.spacing = 10,
  });
  final List<Widget> children;
  final int columns;
  final double minItemWidth;
  final double spacing;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (_, c) {
        var cols = columns;
        while (cols > 1 &&
            (c.maxWidth - spacing * (cols - 1)) / cols < minItemWidth) {
          cols--;
        }
        // Rows, not a Wrap: every box in a row is as tall as the tallest
        // (IntrinsicHeight + stretch), and a short last row's boxes share
        // the full width, so an odd tile fills the gap instead of leaving a
        // hole beside it.
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: spacing,
          children: [
            for (var i = 0; i < children.length; i += cols)
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: spacing,
                  children: [
                    for (var j = i; j < i + cols && j < children.length; j++)
                      Expanded(child: children[j]),
                  ],
                ),
              ),
          ],
        );
      });
}

/// Family name of the bundled dash glyphs (pubspec, assets/fonts).
const kDashFont = 'C360 Dashes';

/// `builder:` for Flutter's date pickers (QA-23).
///
/// The range picker draws "5 Dec – 11 Dec" with an en dash hard-coded in
/// Flutter itself, so the text substitution in `glyphSafe` cannot reach it,
/// and some system fonts (ColorOS) draw that dash as a solid bar. Inside the
/// dialog only, the bundled dash font goes FIRST: it holds nothing but dash
/// and minus glyphs, so every other character still falls back to the
/// phone's own font. Not applied app-wide on purpose: the first family also
/// decides the height of an empty text field.
Widget dashSafePicker(BuildContext context, Widget? child) {
  final t = Theme.of(context);
  return Theme(
    data: t.copyWith(
      textTheme: t.textTheme.apply(fontFamily: kDashFont),
      primaryTextTheme: t.primaryTextTheme.apply(fontFamily: kDashFont),
    ),
    child: child!,
  );
}
