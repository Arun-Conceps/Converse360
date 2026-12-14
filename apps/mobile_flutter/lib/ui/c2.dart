import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../core/theme.dart';
import 'widgets.dart';
import '../core/errors.dart';

// Shared pieces for the business screens (team, analytics, billing, health,
// campaigns...). Same visual language as Home / More: white cards with a soft
// shadow, round green icon tiles, plain app-bar titles.

String fmtInt(num n) => NumberFormat.decimalPattern('en_IN').format(n);

String fmtMoneyMinor(int minor, String currency) => NumberFormat.simpleCurrency(
  name: currency,
  decimalDigits: 0,
).format(minor / 100);

String fmtDate(DateTime? d) =>
    d == null ? kNoValue : DateFormat('d MMM yyyy').format(d.toLocal());

String roleLabel(String role) => switch (role) {
  'owner' => 'Owner',
  'admin' => 'Admin',
  'agent' => 'Agent',
  'viewer' => 'Viewer',
  _ => role,
};

/// The label a member is known by (C2-23). An AGENT holding the campaign
/// grants works in the Campaign view and was badged "Agent" everywhere.
String memberRoleLabel(String role, Iterable<String> capabilities) {
  if (role != 'agent') return roleLabel(role);
  final manager = capabilities.contains('campaign_manager');
  final approver = capabilities.contains('campaign_approver');
  if (manager && approver) return 'Campaign Manager · Approver';
  if (manager) return 'Campaign Manager';
  if (approver) return 'Campaign Approver';
  return 'Agent';
}

/// The signed-in person's OWN role, worded the same on More and My profile.
/// N-10: My profile used [roleLabel] alone and called a Campaign Manager
/// "Agent" while the More card, one tap away, said "Campaign Manager".
String ownRoleLabel(
  String role, {
  required bool campaignManager,
  required bool campaignApprover,
}) => role.isEmpty
    ? ''
    : memberRoleLabel(role, [
        if (campaignManager) 'campaign_manager',
        if (campaignApprover) 'campaign_approver',
      ]);

bool isAdminRole(String? role) => role == 'owner' || role == 'admin';

/// Scrolling page body with pull-to-refresh.
class TabPage extends StatelessWidget {
  const TabPage({super.key, required this.children, this.onRefresh});
  final List<Widget> children;
  final Future<void> Function()? onRefresh;
  @override
  Widget build(BuildContext context) {
    final list = ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        16,
        12,
        16,
        24 + MediaQuery.paddingOf(context).bottom,
      ),
      children: children,
    );
    return MaxWidth(
      child: onRefresh == null
          ? list
          : RefreshIndicator(onRefresh: onRefresh!, child: list),
    );
  }
}

/// White summary card at the top of a page.
class HeroCard extends StatelessWidget {
  const HeroCard({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(18),
    decoration: cardDecoration(radius: 20),
    child: child,
  );
}

class Headline extends StatelessWidget {
  const Headline(this.text, {super.key, this.size = 24});
  final String text;
  final double size;
  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(
      fontSize: size,
      height: 1.15,
      fontWeight: FontWeight.w800,
      letterSpacing: -0.3,
      color: C.fg,
    ),
  );
}

/// One figure in a card: icon tile, number, label (Home's stat style).
/// [value] null = still loading.
class Kpi extends StatelessWidget {
  const Kpi(
    this.value,
    this.label, {
    super.key,
    this.onTap,
    this.hint,
    this.icon,
  });
  final String? value;
  final String label;
  final String? hint;
  final IconData? icon;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => Semantics(
    // C2-04: one node a screen reader reads as "Median first response:
    // 4 min", rather than nothing at all.
    container: true,
    button: onTap != null,
    label: value == null
        ? '$label: loading'
        : '$label: $value${hint == null ? '' : '. $hint'}',
    excludeSemantics: true,
    child: Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Ink(
          decoration: cardDecoration(),
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              if (icon != null) IconTile(icon!, size: 34),
              value == null
                  ? const SizedBox(
                      height: 24,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ),
                    )
                  : Text(
                      value!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 24,
                        height: 1,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.3,
                  color: C.muted,
                  fontWeight: FontWeight.w500,
                ),
              ),
              if (hint != null)
                Text(hint!, style: TextStyle(fontSize: 11, color: C.warn)),
            ],
          ),
        ),
      ),
    ),
  );
}

class KpiGrid extends StatelessWidget {
  const KpiGrid(this.children, {super.key});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) =>
      ResponsiveGrid(minItemWidth: 130, children: children);
}

/// Simple bar chart; the tallest bar is solid brand green.
class Bars extends StatelessWidget {
  const Bars(this.values, this.labels, {super.key, this.height = 130});
  final List<num> values;
  final List<String> labels;
  final double height;
  @override
  Widget build(BuildContext context) {
    final maxV = values.fold<num>(0, (a, b) => b > a ? b : a);
    final top = maxV == 0 ? -1 : values.indexOf(maxV);
    // C2-04: the chart is read as its numbers, one "label: value" each.
    return Semantics(
      container: true,
      label: [
        for (var i = 0; i < values.length; i++)
          '${labels[i]}: ${fmtInt(values[i])}',
      ].join(', '),
      excludeSemantics: true,
      child: SizedBox(
        height: height,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          spacing: 8,
          children: [
            for (var i = 0; i < values.length; i++)
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Text(
                      values[i] == 0 ? '' : fmtInt(values[i]),
                      style: TextStyle(fontSize: 10, color: C.muted),
                    ),
                    const SizedBox(height: 3),
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 350),
                      height: maxV == 0
                          ? 4
                          : (4 + (height - 40) * values[i] / maxV).toDouble(),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(6),
                        color: i == top ? C.accent : C.accentSoft,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      labels[i],
                      maxLines: 1,
                      overflow: TextOverflow.clip,
                      style: TextStyle(fontSize: 10.5, color: C.muted),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Plain white card (the surface lists and charts sit on).
class SoftCard extends StatelessWidget {
  const SoftCard({super.key, required this.child, this.padding = 16});
  final Widget child;
  final double padding;
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: EdgeInsets.all(padding),
    decoration: cardDecoration(radius: 18),
    child: child,
  );
}

/// Label on the left, value on the right.
class KeyValueRow extends StatelessWidget {
  const KeyValueRow(this.label, this.value, {super.key, this.trailing});
  final String label;
  final String? value;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 9),
    child: Row(
      children: [
        Expanded(
          child: Text(label, style: TextStyle(color: C.muted)),
        ),
        trailing ??
            Text(
              value ?? kNoValue,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
      ],
    ),
  );
}

class Callout extends StatelessWidget {
  const Callout(this.text, {super.key, this.icon = Icons.info_outline});
  final String text;
  final IconData icon;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: C.surface2,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Icon(icon, size: 16, color: C.muted),
        Expanded(
          child: Text(text, style: TextStyle(fontSize: 12, color: C.muted)),
        ),
      ],
    ),
  );
}

/// Shortcut tile: icon tile over a label, on a white card.
class QuickAction extends StatelessWidget {
  const QuickAction(
    this.label, {
    super.key,
    required this.onTap,
    this.icon = Icons.chevron_right,
  });
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Material(
    color: Colors.transparent,
    child: InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Ink(
        decoration: cardDecoration(),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        child: Row(
          spacing: 10,
          children: [
            IconTile(icon, size: 34),
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 13.5,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class QuickActions extends StatelessWidget {
  const QuickActions(this.children, {super.key});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) =>
      ResponsiveGrid(minItemWidth: 140, children: children);
}

/// A tappable list row: icon tile, title, subtitle, trailing.
class MenuRow extends StatelessWidget {
  const MenuRow({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.onTap,
    this.trailing,
    this.danger = false,
    this.leading,
  });
  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final Widget? trailing;
  final Widget? leading;
  final bool danger;
  @override
  Widget build(BuildContext context) => Material(
    color: C.surface,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
        child: Row(
          spacing: 14,
          children: [
            leading ??
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: danger ? C.badSoft : C.accentSoft,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(icon, color: danger ? C.bad : C.accent, size: 22),
                ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: danger ? C.bad : C.fg,
                    ),
                  ),
                  if (subtitle != null)
                    Text(
                      subtitle!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: C.muted, fontSize: 12.5),
                    ),
                ],
              ),
            ),
            trailing ??
                (onTap == null
                    ? const SizedBox.shrink()
                    : Icon(Icons.chevron_right, color: C.muted, size: 22)),
          ],
        ),
      ),
    ),
  );
}

class MenuGroup extends StatelessWidget {
  const MenuGroup(this.children, {super.key});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Container(
    decoration: cardDecoration(radius: 18),
    clipBehavior: Clip.antiAlias,
    child: Column(
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) const Divider(height: 1, indent: 70),
          children[i],
        ],
      ],
    ),
  );
}

/// Renders an AsyncValue: spinner, readable error with retry, or [data].
class AsyncSection<T> extends StatelessWidget {
  const AsyncSection(
    this.value, {
    super.key,
    required this.data,
    required this.onRetry,
  });
  final AsyncValue<T> value;
  final Widget Function(T) data;
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => value.when(
    data: data,
    loading: () => const Padding(
      padding: EdgeInsets.all(24),
      child: Center(child: CircularProgressIndicator()),
    ),
    error: (e, _) => SoftCard(
      child: Column(
        spacing: 8,
        children: [
          Text(
            'Could not load this. ${friendlyError(e)}',
            textAlign: TextAlign.center,
            style: TextStyle(color: C.muted),
          ),
          TextButton(onPressed: onRetry, child: const Text('Try again')),
        ],
      ),
    ),
  );
}

void toast(BuildContext context, String text) => ScaffoldMessenger.of(context)
    .showSnackBar(
      SnackBar(behavior: SnackBarBehavior.floating, content: Text(text)),
    );

/// Presence dot: online green, away amber, busy red, offline grey.
class AvailabilityDot extends StatelessWidget {
  const AvailabilityDot(this.value, {super.key, this.size = 10});
  final String value;
  final double size;
  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: switch (value) {
        'online' => C.accent,
        'away' => C.warn,
        'busy' => C.bad,
        _ => C.muted,
      },
      border: Border.all(color: Colors.white, width: 1.5),
    ),
  );
}
