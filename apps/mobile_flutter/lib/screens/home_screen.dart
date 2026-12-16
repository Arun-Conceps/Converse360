import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/inbox_logic.dart';
import '../core/theme.dart';
import '../state/access.dart';
import '../state/auth.dart';
import '../state/data.dart';
import '../ui/widgets.dart';
import 'home_insights.dart';
import '../ui/notification_bell.dart';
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
    final attention = convs.where((c) => c.unreadCount > 0).take(5).toList();
    final open = convs.where((c) => !c.isClosed).length;
    final waiting = convs.where(awaitingReply).length;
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
          const NotificationBell(),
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
                        waitingCount: waiting,
                        open: open,
                        mine: mine,
                        unassigned: convs
                            .where((c) => !c.isClosed && c.assignedAgentId == null)
                            .length,
                        onOpen: () => context.go('/inbox'),
                      ),
                    if (agentView) ...[
                      const SizedBox(height: 12),
                      const HomeFollowUps(),
                      SectionLabel(
                        'Needs attention',
                        trailing: attention.isEmpty
                            ? null
                            : Text(
                                '${attention.length} chats',
                                style: TextStyle(
                                  color: C.accent,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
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

/// The first card on Home: what the inbox needs RIGHT NOW. One big number
/// (open conversations), the unread count in the pill, a callout that says
/// whether anybody is waiting, and the split between you and the team.
/// A white card like every other card on Home; colour is reserved for the
/// waiting callout and the Inbox button, so the eye lands there.
class _Hero extends StatelessWidget {
  const _Hero({
    required this.unread,
    required this.waitingCount,
    required this.open,
    required this.mine,
    required this.unassigned,
    required this.onOpen,
  });
  final int unread;
  /// Open chats where the customer spoke last ([awaitingReply]).
  final int waitingCount;
  final int open;
  final int mine;
  final int unassigned;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug',
        'Sep', 'Oct', 'Nov', 'Dec'];
    final waiting = waitingCount > 0;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: onOpen,
        child: Ink(
          decoration: cardDecoration(radius: 24),
          child: Stack(children: [
            // A faint chat glyph in the corner; purely ornamental.
            Positioned(
              right: -14,
              top: -12,
              child: ExcludeSemantics(
                child: Icon(Icons.forum_rounded,
                    size: 110, color: C.accent.withValues(alpha: 0.06)),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    _LiveDot(color: waiting ? C.warn : C.accent),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                          'Conversations · ${now.day} ${months[now.month - 1]}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: C.muted, fontSize: 13.5)),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: C.accentSoft,
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Row(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 5,
                          children: [
                            Icon(Icons.mark_chat_unread_rounded,
                                size: 14, color: C.accent),
                            Text('$unread unread',
                                style: TextStyle(
                                  color: C.accent,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 12.5,
                                )),
                          ]),
                    ),
                  ]),
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text('$open',
                          style: TextStyle(
                              fontSize: 40,
                              height: 1,
                              fontWeight: FontWeight.w700,
                              color: C.fg,
                              letterSpacing: -1)),
                      const SizedBox(width: 8),
                      Text('open chats',
                          style: TextStyle(fontSize: 15, color: C.muted)),
                    ],
                  ),
                  const SizedBox(height: 12),
                  // Soft amber when somebody is waiting, soft green when not.
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: waiting ? C.warnSoft : C.accentSoft,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(spacing: 8, children: [
                      Icon(
                          waiting
                              ? Icons.schedule_rounded
                              : Icons.check_circle_rounded,
                          size: 18,
                          color: waiting ? C.warn : C.accent),
                      Expanded(
                        child: Text(
                          waiting
                              ? '$waitingCount ${waitingCount == 1 ? 'customer is' : 'customers are'} waiting for a reply'
                              : 'Nobody is waiting for a reply',
                          style: TextStyle(
                              color: waiting ? C.warn : C.accent,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600),
                        ),
                      ),
                    ]),
                  ),
                  const SizedBox(height: 12),
                  Row(spacing: 8, children: [
                    Expanded(
                      child: _Mini(
                          icon: Icons.person_rounded,
                          value: mine,
                          label: 'Mine'),
                    ),
                    Expanded(
                      child: _Mini(
                          icon: Icons.person_off_rounded,
                          value: unassigned,
                          label: 'Unassigned'),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        gradient: kBrandGradient,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 4,
                          children: [
                            Text('Inbox',
                                style: TextStyle(
                                    color: C.dark ? C.onAccent : Colors.white,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600)),
                            Icon(Icons.arrow_forward_rounded,
                                size: 16,
                                color: C.dark ? C.onAccent : Colors.white),
                          ]),
                    ),
                  ]),
                ],
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// A dot with a soft halo that breathes, so the card reads as live.
/// Holds still when the system asks for reduced motion.
class _LiveDot extends StatefulWidget {
  const _LiveDot({required this.color});
  final Color color;
  @override
  State<_LiveDot> createState() => _LiveDotState();
}

class _LiveDotState extends State<_LiveDot>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1600));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.stop();
      _c.value = 0;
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
  Widget build(BuildContext context) => SizedBox(
        width: 14,
        height: 14,
        child: AnimatedBuilder(
          animation: _c,
          builder: (_, _) => Stack(alignment: Alignment.center, children: [
            Container(
              width: 6 + 8 * _c.value,
              height: 6 + 8 * _c.value,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: widget.color.withValues(alpha: 0.45 * (1 - _c.value)),
              ),
            ),
            Container(
              width: 8,
              height: 8,
              decoration:
                  BoxDecoration(color: widget.color, shape: BoxShape.circle),
            ),
          ]),
        ),
      );
}

class _Mini extends StatelessWidget {
  const _Mini({required this.icon, required this.value, required this.label});
  final IconData icon;
  final int value;
  final String label;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: C.surface2,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(spacing: 7, children: [
          Icon(icon, size: 17, color: C.muted),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('$value',
                    style: TextStyle(
                        color: C.fg,
                        fontWeight: FontWeight.w600,
                        fontSize: 16,
                        height: 1.1)),
                Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: C.muted, fontSize: 11.5)),
              ],
            ),
          ),
        ]),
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
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    preview,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: C.muted, fontSize: 13),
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
                  fontWeight: FontWeight.w600,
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
    child: Column(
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
          style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600),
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
