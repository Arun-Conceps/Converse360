import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/inbox_logic.dart';
import '../core/theme.dart';
import '../state/access.dart';
import '../state/auth.dart';
import '../state/data.dart';
import '../state/data_more.dart';
import '../ui/widgets.dart';
import 'home_insights.dart';
import 'role_header.dart';
import 'sign_in_success.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  static String _greeting() {
    final h = DateTime.now().hour;
    if (h < 12) return 'Good morning';
    if (h < 17) return 'Good afternoon';
    return 'Good evening';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    maybeShowSignInSuccess(context, ref);
    final auth = ref.watch(authProvider);
    final convs = ref.watch(conversationsProvider).value ?? const [];
    final unread = convs.fold<int>(0, (a, c) => a + c.unreadCount);
    final alerts =
        ref.watch(notificationsProvider).value?.where((n) => n.unread).length ??
        0;
    final attention = convs.where((c) => c.unreadCount > 0).take(5).toList();
    final open = convs.where((c) => !c.isClosed).length;
    final mine = convs.where((c) => c.assignedAgentId == auth.userId).length;
    final view = ref.watch(roleViewProvider);
    // Inbox overview for whoever answers chats: Agent, and Management
    // (which sees every module). The Campaign role has no inbox.
    final agentView = view != RoleView.campaign;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        toolbarHeight: 74,
        title: RoleHeader(greeting: _greeting()),
        actions: [
          const LogoPill(),
          const SizedBox(width: 8),
          _Bell(count: alerts, onTap: () => context.push('/notifications')),
          const SizedBox(width: 16),
        ],
      ),
      body: MaxWidth(
        child: Column(
          children: [
            if (auth.workspace?.standing == 'grace')
              const BannerStrip(
                'Your last payment is late. The workspace still works.',
              ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: () async {
                  refreshHomeInsights(ref);
                  ref.invalidate(conversationsProvider);
                  await ref.read(conversationsProvider.future);
                },
                // Bottom inset = the floating nav bar, which the page scrolls behind.
                child: ListView(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    12,
                    16,
                    16 + MediaQuery.paddingOf(context).bottom,
                  ),
                  children: [
                    // The Campaign role has no inbox, so no inbox card.
                    if (agentView)
                      _Hero(
                        unread: unread,
                        open: open,
                        mine: mine,
                        showInbox: agentView,
                        onOpen: () => context.go('/inbox'),
                      ),
                    if (agentView) ...[
                      const SectionLabel('Overview'),
                      IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 10,
                          children: [
                            _Stat(
                              icon: Icons.mark_chat_unread_outlined,
                              value: unread,
                              label: 'Unread',
                              onTap: () => context.go('/inbox'),
                            ),
                            _Stat(
                              icon: Icons.forum_outlined,
                              value: open,
                              label: 'Open chats',
                              onTap: () => context.go('/inbox'),
                            ),
                            _Stat(
                              icon: Icons.assignment_ind_outlined,
                              value: mine,
                              label: 'Assigned\nto me',
                              onTap: () => context.go('/inbox'),
                            ),
                          ],
                        ),
                      ),
                      const HomeFollowUps(),
                      SectionLabel(
                        'Needs attention',
                        trailing: attention.isEmpty
                            ? null
                            : Text(
                                '${attention.length} chats',
                                style: const TextStyle(
                                  color: C.accent,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                      ),
                      attention.isEmpty
                          ? const _CaughtUp()
                          : Container(
                              decoration: cardDecoration(radius: 18),
                              clipBehavior: Clip.antiAlias,
                              child: Column(
                                children: [
                                  for (
                                    var i = 0;
                                    i < attention.length;
                                    i++
                                  ) ...[
                                    if (i > 0)
                                      const Divider(height: 1, indent: 72),
                                    _ChatRow(
                                      name: contactName(attention[i].contact),
                                      preview:
                                          attention[i].lastMessageText ?? '',
                                      count: attention[i].unreadCount,
                                      onTap: () => context.push(
                                        '/chat/${attention[i].id}',
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                    ],
                    HomeInsights(view: view),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Bell in a soft green circle; the green count badge sits on its top-right.
class _Bell extends StatelessWidget {
  const _Bell({required this.count, required this.onTap});
  final int count;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: count > 0 ? 'Notifications, $count unread' : 'Notifications',
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: SizedBox(
        width: 46,
        height: 46,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFE4E8EE)),
              ),
              child: Center(
                child: Icon(
                  count > 0
                      ? Icons.notifications_active_outlined
                      : Icons.notifications_none_rounded,
                  color: C.fg,
                  size: 25,
                ),
              ),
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
                      fontWeight: FontWeight.w800,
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

/// The first card on Home: white on the shaded page (like the BGR app's
/// "Today's sales" card) — live dot and date, one big figure, a pill, and a
/// footer line with the next numbers that matter.
class _Hero extends StatelessWidget {
  const _Hero({
    required this.unread,
    required this.open,
    required this.mine,
    required this.showInbox,
    required this.onOpen,
  });
  final int unread;
  final int open;
  final int mine;
  final bool showInbox;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final date = '${now.day} ${months[now.month - 1]}';
    final caughtUp = unread == 0;
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
      decoration: cardDecoration(radius: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 9,
                height: 9,
                decoration: BoxDecoration(
                  color: caughtUp
                      ? const Color(0xFF22C55E)
                      : const Color(0xFFF59E0B),
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Inbox · $date',
                  style: const TextStyle(color: C.muted, fontSize: 14),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: caughtUp
                      ? const Color(0xFFE3EEFF)
                      : const Color(0xFFFFF1DC),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  '$unread unread',
                  style: TextStyle(
                    color: caughtUp
                        ? const Color(0xFF1D4ED8)
                        : const Color(0xFFB45309),
                    fontWeight: FontWeight.w800,
                    fontSize: 13,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            caughtUp ? 'All caught up' : '$unread waiting',
            style: const TextStyle(
              color: C.fg,
              fontSize: 30,
              fontWeight: FontWeight.w900,
              letterSpacing: -0.5,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            caughtUp
                ? 'No customer is waiting for a reply.'
                : 'Customers are waiting for a reply.',
            style: const TextStyle(color: C.muted, fontSize: 13.5),
          ),
          const SizedBox(height: 14),
          const Divider(height: 1),
          const SizedBox(height: 10),
          Row(
            children: [
              const Icon(Icons.forum_outlined, size: 18, color: C.muted),
              const SizedBox(width: 8),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      const TextSpan(text: 'Open '),
                      TextSpan(
                        text: '$open',
                        style: const TextStyle(
                          color: C.fg,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const TextSpan(text: '  ·  Mine '),
                      TextSpan(
                        text: '$mine',
                        style: const TextStyle(
                          color: C.fg,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                  style: const TextStyle(color: C.muted, fontSize: 13.5),
                ),
              ),
              if (showInbox)
                TextButton(
                  onPressed: onOpen,
                  style: TextButton.styleFrom(
                    foregroundColor: C.accent,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 36),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 4,
                    children: [
                      Text(
                        'Open inbox',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                      Icon(Icons.arrow_forward, size: 16),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({
    required this.icon,
    required this.value,
    required this.label,
    required this.onTap,
  });
  final IconData icon;
  final int value;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Material(
      color: C.surface,
      borderRadius: BorderRadius.circular(16),
      elevation: 0,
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
              IconTile(icon, size: 34),
              Text(
                '$value',
                style: const TextStyle(
                  fontSize: 24,
                  height: 1,
                  fontWeight: FontWeight.w800,
                ),
              ),
              // No fixed height: grows with the phone's font size.
              // IntrinsicHeight on the row keeps all three boxes equal.
              Flexible(
                child: Text(
                  label,
                  style: const TextStyle(
                    fontSize: 12,
                    height: 1.3,
                    color: C.muted,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _ChatRow extends StatelessWidget {
  const _ChatRow({
    required this.name,
    required this.preview,
    required this.count,
    required this.onTap,
  });
  final String name;
  final String preview;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: C.surface,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Row(
          spacing: 12,
          children: [
            AppAvatar(name, size: 44),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    preview,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: C.muted, fontSize: 13),
                  ),
                ],
              ),
            ),
            Container(
              constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
              padding: const EdgeInsets.symmetric(horizontal: 7),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: C.accent,
                borderRadius: BorderRadius.circular(99),
              ),
              child: Text(
                '$count',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _CaughtUp extends StatelessWidget {
  const _CaughtUp();
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 20),
    decoration: cardDecoration(radius: 18),
    child: const Column(
      spacing: 8,
      children: [
        CircleAvatar(
          radius: 28,
          backgroundColor: C.accentSoft,
          child: Icon(Icons.task_alt, color: C.accent, size: 28),
        ),
        SizedBox(height: 2),
        Text(
          'All caught up',
          style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
        ),
        Text(
          'Chats with unread messages will show up here.',
          textAlign: TextAlign.center,
          style: TextStyle(color: C.muted, fontSize: 12.5),
        ),
      ],
    ),
  );
}
