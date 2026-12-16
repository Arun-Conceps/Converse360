import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/theme.dart';
import '../state/access.dart';
import '../state/data.dart';
import '../state/data_c2.dart' show presenceHeartbeatProvider;
import '../state/resume_refresh.dart';
import '../ui/polish.dart';
import 'more_screen.dart' show MenuTab, showMoreMenu;

/// Branch order in router.dart. The bar shows five of them, chosen by the
/// role view (C2.0 handoff section 3); the rest stay reachable from Home
/// and More.
abstract final class Branch {
  static const home = 0,
      inbox = 1,
      contacts = 2,
      tasks = 3,
      team = 4,
      analytics = 5,
      billing = 6,
      campaigns = 7,
      audience = 8,
      reports = 9,
      more = 10;
}

/// Pure: the five tabs of a role view, as branch indexes.
List<int> tabsFor(RoleView v) => switch (v) {
  // Owner/Admin see everything: the busiest four here, the rest (Contacts,
  // Analytics, Plan & billing, Audience, Reports…) one tap away in More.
  RoleView.management => const [
    Branch.home,
    Branch.inbox,
    Branch.campaigns,
    Branch.team,
    Branch.more,
  ],
  RoleView.agent => const [
    Branch.home,
    Branch.inbox,
    Branch.contacts,
    Branch.tasks,
    Branch.more,
  ],
  RoleView.campaign => const [
    Branch.home,
    Branch.campaigns,
    Branch.audience,
    Branch.reports,
    Branch.more,
  ],
};

/// The branches visited, oldest first, each once (QA-28). Back steps to the
/// PREVIOUS branch, the way Android bottom navigation is expected to work:
/// More -> Contacts -> Back returns to More, not to Home. Pure, so it is
/// unit-tested; [AppShell] holds one per signed-in shell.
class BranchHistory {
  final _visits = <int>[];

  List<int> get visits => List.unmodifiable(_visits);

  /// Record [branch] as current. Revisiting moves it to the end rather than
  /// growing the list, so Back never loops between two tabs.
  void visit(int branch) {
    if (_visits.isNotEmpty && _visits.last == branch) return;
    _visits
      ..remove(branch)
      ..add(branch);
    if (_visits.length > 10) _visits.removeAt(0);
  }

  /// Where Back from [current] goes: the branch before it, else Home, else
  /// null (already on Home with nothing behind: ask before leaving).
  int? back(int current) {
    _visits.remove(current);
    if (_visits.isNotEmpty) return _visits.last;
    return current == Branch.home ? null : Branch.home;
  }
}

/// One history per shell; a workspace switch reloads the app (CLAUDE.md), so
/// it never carries a previous workspace's tabs.
final branchHistoryProvider = Provider<BranchHistory>((_) => BranchHistory());

class AppShell extends ConsumerWidget {
  const AppShell({super.key, required this.shell});
  final StatefulNavigationShell shell;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unread =
        ref
            .watch(conversationsProvider)
            .value
            ?.fold<int>(0, (a, c) => a + c.unreadCount) ??
        0;
    final view = ref.watch(roleViewProvider);
    final tabs = tabsFor(view);
    final history = ref.read(branchHistoryProvider)..visit(shell.currentIndex);
    // Present to the team while the app is open (QA-15).
    ref.watch(presenceHeartbeatProvider);
    // Lists and counters catch up after the phone was asleep (QA-25).
    ref.watch(resumeRefreshProvider);
    NavItem item(int b) => switch (b) {
      Branch.home => const NavItem(
        Icons.home_outlined,
        Icons.home_rounded,
        'Home',
      ),
      Branch.inbox => NavItem(
        Icons.chat_bubble_outline,
        Icons.chat_bubble_rounded,
        'Inbox',
        badge: unread,
      ),
      Branch.contacts => const NavItem(
        Icons.people_outline,
        Icons.people_rounded,
        'Contacts',
      ),
      Branch.tasks => const NavItem(
        Icons.task_alt_outlined,
        Icons.task_alt,
        'Tasks',
      ),
      Branch.team => const NavItem(
        Icons.groups_outlined,
        Icons.groups_rounded,
        'Team',
      ),
      Branch.analytics => const NavItem(
        Icons.bar_chart_outlined,
        Icons.bar_chart_rounded,
        'Analytics',
      ),
      Branch.billing => const NavItem(
        Icons.credit_card_outlined,
        Icons.credit_card,
        'Billing',
      ),
      Branch.campaigns => const NavItem(
        Icons.campaign_outlined,
        Icons.campaign_rounded,
        'Campaigns',
      ),
      Branch.audience => const NavItem(
        Icons.groups_2_outlined,
        Icons.groups_2,
        'Audience',
      ),
      Branch.reports => const NavItem(
        Icons.insights_outlined,
        Icons.insights,
        'Reports',
      ),
      _ => const NavItem(
        Icons.grid_view_outlined,
        Icons.grid_view_rounded,
        'More',
      ),
    };
    // extendBody: pages scroll BEHIND the floating bar, so there is no grey
    // band around it. Scaffold then reports the bar's height as the body's
    // bottom padding, which lists add to their own (see Home / More).
    final scaffold = Scaffold(
      extendBody: true,
      body: shell,
      bottomNavigationBar: FloatingNavBar(
        // A branch outside this view's five (opened from Home or More)
        // highlights nothing rather than the wrong tab.
        index: tabs.indexOf(shell.currentIndex),
        // More opens the menu sheet instead of a page; every other tab
        // switches branch. The sheet lists the tabs too, current one ticked.
        onTap: (i) {
          if (tabs[i] == Branch.more) {
            showMoreMenu(context, tabs: [
              for (final b in tabs)
                if (b != Branch.more)
                  MenuTab(
                    icon: item(b).icon,
                    title: item(b).label,
                    hint: _tabHint(b),
                    selected: b == shell.currentIndex,
                    onTap: () => shell.goBranch(b),
                  ),
            ]);
            return;
          }
          shell.goBranch(
            tabs[i],
            initialLocation: tabs[i] == shell.currentIndex,
          );
        },
        items: [for (final b in tabs) item(b)],
      ),
    );
    // Android back at the top of a tab steps back to the previous tab
    // (QA-28), then Home; on Home it asks before leaving, so one stray swipe
    // does not close the app. Screens pushed above the shell (a chat, a
    // contact) still pop normally: this only runs when nothing is left to pop.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final to = history.back(shell.currentIndex);
        if (to != null) {
          shell.goBranch(to);
          return;
        }
        history.visit(Branch.home);
        if (await confirmExit(context)) SystemNavigator.pop();
      },
      child: scaffold,
    );
  }
}

/// One-line description of a tab, for its row in the More menu.
String _tabHint(int b) => switch (b) {
      Branch.home => 'Your day: chats waiting, team and campaigns',
      Branch.inbox => 'Every conversation, by channel',
      Branch.contacts => 'Everyone you talk to',
      Branch.audience => 'Reachable contacts, opt-outs, segments',
      Branch.reports => 'Delivered, read and replied',
      Branch.tasks => 'Chats waiting on your reply',
      Branch.team => 'People, roles and who is online',
      Branch.analytics => 'Conversations, channels, agents',
      Branch.billing => 'Plan, seats and payments',
      Branch.campaigns => 'Campaign reports and templates',
      _ => 'Open',
    };

class NavItem {
  const NavItem(this.icon, this.selectedIcon, this.label, {this.badge = 0});
  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final int badge;
}

/// A white bar floating above the page with rounded ends. The selected tab
/// gets a soft green pill behind a filled green icon and a bold green label;
/// everything stays inside the bar, so nothing overlaps the page.
class FloatingNavBar extends StatelessWidget {
  const FloatingNavBar({
    super.key,
    required this.index,
    required this.onTap,
    required this.items,
  });
  final int index;
  final ValueChanged<int> onTap;
  final List<NavItem> items;

  static const _barHeight = 68.0;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(14, 0, 14, bottomGap(context)),
      // A 1.5px gradient rim (cream → mint → blue) around a white bar.
      child: Container(
        height: _barHeight,
        padding: const EdgeInsets.all(1.5),
        decoration: BoxDecoration(
          gradient: kNavEdgeGradient,
          borderRadius: BorderRadius.circular(26),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF1B3A6B).withValues(alpha: 0.12),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 5.5),
          decoration: BoxDecoration(
            color: C.surface.withValues(alpha: 0.96),
            borderRadius: BorderRadius.circular(24.5),
          ),
          child: Row(
            children: [
              for (var i = 0; i < items.length; i++)
                Expanded(
                  child: _Tab(
                    item: items[i],
                    selected: i == index,
                    onTap: () => onTap(i),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Space under the floating bar, by how the phone is navigated:
/// - Gesture navigation: the system inset is only the thin home-handle strip
///   (about 16–24dp). No safe area — the bar sits near the bottom edge.
/// - 3-button navigation: the inset is the full button row (about 48dp). Keep
///   it, or the Back / Home buttons would sit on top of the bar.
/// Flutter exposes no "navigation mode" flag, so the inset's size is the
/// signal; 32dp separates the two on every Android version we target.
double bottomGap(BuildContext context) {
  final inset = MediaQuery.viewPaddingOf(context).bottom;
  const gestureOnly = 32.0;
  if (inset <= gestureOnly) return 8; // gesture nav, or no system bar at all
  return inset + 6; // button nav: clear the buttons
}

class _Tab extends StatelessWidget {
  const _Tab({required this.item, required this.selected, required this.onTap});
  final NavItem item;
  final bool selected;
  final VoidCallback onTap;

  static const _dur = Duration(milliseconds: 220);

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: item.badge > 0
          ? '${item.label}, ${item.badge} unread'
          : item.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ExcludeSemantics(
          child: AnimatedContainer(
            duration: _dur,
            curve: Curves.easeOut,
            margin: const EdgeInsets.symmetric(horizontal: 3),
            decoration: BoxDecoration(
              color: selected ? C.accentSoft : Colors.transparent,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: 3,
              children: [
                _WithBadge(
                  count: item.badge,
                  onGreen: false,
                  child: Icon(
                    selected ? item.selectedIcon : item.icon,
                    size: 23,
                    color: selected ? C.accent : C.muted,
                  ),
                ),
                AnimatedDefaultTextStyle(
                  duration: _dur,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w600,
                    color: selected ? C.accent : C.muted,
                  ),
                  child: Text(
                    item.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _WithBadge extends StatelessWidget {
  const _WithBadge({
    required this.count,
    required this.onGreen,
    required this.child,
  });
  final int count;
  final bool onGreen;
  final Widget child;
  @override
  Widget build(BuildContext context) => Badge(
    isLabelVisible: count > 0,
    backgroundColor: onGreen ? Colors.white : C.accent,
    textColor: onGreen ? C.accent : Colors.white,
    label: Text(
      count > 99 ? '99+' : '$count',
      style: const TextStyle(fontWeight: FontWeight.w600),
    ),
    child: child,
  );
}

/// "Exit Converse360?" — asked when Back would close the app.
Future<bool> confirmExit(BuildContext context) async {
  return showConfirm(
    context,
    icon: Icons.logout_rounded,
    title: 'Exit Converse360?',
    body: 'Are you sure you want to exit the app?',
    cancelLabel: 'Stay',
    action: 'Exit',
  );
}
