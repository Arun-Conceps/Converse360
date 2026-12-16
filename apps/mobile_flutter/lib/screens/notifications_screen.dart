import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/inbox_logic.dart';
import '../core/models.dart';
import '../core/models_more.dart';
import '../core/theme.dart';
import '../state/auth.dart';
import '../state/data.dart';
import '../state/data_more.dart';
import '../ui/widgets.dart';
import '../core/errors.dart';
import '../ui/polish.dart';

/// Notifications grouped by day. Unread ones are tinted and carry a dot; the
/// label under each title says what kind of thing happened.
class NotificationsScreen extends ConsumerWidget {
  const NotificationsScreen({super.key});

  static (IconData, String) _kind(
    AppNotification x,
    Map<String, Conversation> chats,
    String me,
  ) => switch (x.type) {
    'note_mention' => (Icons.alternate_email, 'Mention'),
    'conversation_assigned' => (
      Icons.person_add_alt_1_outlined,
      assignmentLabel(
        chats[x.conversationId]?.assignedAgentId,
        me,
        known: chats.containsKey(x.conversationId),
      ),
    ),
    'automation' => (Icons.bolt_outlined, 'Automation'),
    'campaign_approval' => (Icons.fact_check_outlined, 'Campaign approval'),
    _ => (Icons.notifications_none, 'Update'),
  };

  static String _day(DateTime t) {
    final now = DateTime.now();
    final d = DateTime(t.year, t.month, t.day);
    final today = DateTime(now.year, now.month, now.day);
    final diff = today.difference(d).inDays;
    if (diff <= 0) return 'Today';
    if (diff == 1) return 'Yesterday';
    if (diff < 7) return 'This week';
    return 'Earlier';
  }

  Future<void> _open(BuildContext context, WidgetRef ref, AppNotification x) async {
    if (x.unread) {
      await markNotificationRead(x.id);
      ref.invalidate(notificationsProvider);
    }
    if (!context.mounted) return;
    if (x.conversationId != null) {
      context.push('/chat/${x.conversationId}');
    } else if (x.type == 'campaign_approval') {
      context.push('/approvals');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final n = ref.watch(notificationsProvider);
    final accountId = ref.watch(accountIdProvider);
    final me = ref.watch(authProvider).userId ?? '';
    final chats = {
      for (final c in ref.watch(conversationsProvider).value ?? const <Conversation>[])
        c.id: c,
    };
    final unread = n.value?.where((x) => x.unread).length ?? 0;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Notifications'),
        leading: IconButton(
            tooltip: 'Back',
          icon: const Icon(Icons.chevron_left, size: 28),
            // Opened from a notification tap there may be nothing below.
            onPressed: () =>
                context.canPop() ? context.pop() : context.go('/home')),
      ),
      body: n.when(
        loading: () => const LoadingView(),
        error: (e, _) => EmptyState('Could not load notifications', hint: friendlyError(e)),
        data: (list) {
          if (list.isEmpty) return const _Empty();
          // Keep the server's newest-first order; split into day groups.
          final groups = <String, List<AppNotification>>{};
          for (final x in list) {
            groups.putIfAbsent(_day(x.createdAt), () => []).add(x);
          }
          return RefreshIndicator(
            onRefresh: () async => ref.refresh(notificationsProvider.future),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              children: [
                _TopBar(
                  unread: unread,
                  total: list.length,
                  onMarkAll: unread > 0 && accountId != null
                      ? () async {
                          await markAllNotificationsRead(accountId);
                          ref.invalidate(notificationsProvider);
                        }
                      : null,
                ),
                for (final g in groups.entries) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(6, 20, 6, 8),
                    child: Text(g.key.toUpperCase(),
                        style: TextStyle(
                            color: C.muted,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.8)),
                  ),
                  Container(
                    decoration: BoxDecoration(
                      color: C.surface,
                      borderRadius: BorderRadius.circular(18),
                      boxShadow: [
                        BoxShadow(
                            color: Colors.black.withValues(alpha: 0.04),
                            blurRadius: 10,
                            offset: const Offset(0, 3)),
                      ],
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Column(children: [
                      for (var i = 0; i < g.value.length; i++) ...[
                        if (i > 0) const Divider(height: 1, indent: 70),
                        _Row(
                          x: g.value[i],
                          kind: _kind(g.value[i], chats, me),
                          onTap: () => _open(context, ref, g.value[i]),
                        ),
                      ],
                    ]),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.unread, required this.total, this.onMarkAll});
  final int unread;
  final int total;
  final VoidCallback? onMarkAll;

  @override
  Widget build(BuildContext context) => Row(children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
              color: unread > 0 ? C.accent : C.surface2,
              borderRadius: BorderRadius.circular(99)),
          child: Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [
            Icon(
                unread > 0
                    ? Icons.mark_email_unread_outlined
                    : Icons.done_all,
                size: 16,
                color: unread > 0 ? C.onAccent : C.muted),
            Text(unread > 0 ? '$unread unread' : 'All caught up',
                style: TextStyle(
                    color: unread > 0 ? C.onAccent : C.muted,
                    fontWeight: FontWeight.w600,
                    fontSize: 13)),
          ]),
        ),
        const SizedBox(width: 8),
        Text('of $total',
            style: TextStyle(color: C.muted, fontSize: 12.5)),
        const Spacer(),
        if (onMarkAll != null)
          TextButton.icon(
            onPressed: onMarkAll,
            style: TextButton.styleFrom(
                foregroundColor: C.accent,
                minimumSize: const Size(0, kHit),
                textStyle: const TextStyle(fontWeight: FontWeight.w600)),
            icon: const Icon(Icons.done_all, size: 18),
            label: const Text('Mark all read'),
          ),
      ]);
}

class _Row extends StatelessWidget {
  const _Row({required this.x, required this.kind, required this.onTap});
  final AppNotification x;
  final (IconData, String) kind;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final unread = x.unread;
    return Material(
      color: unread ? C.accentSoft.withValues(alpha: 0.45) : C.surface,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 12, 14),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 14, children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                  color: unread ? C.accent : C.accentSoft,
                  borderRadius: BorderRadius.circular(12)),
              child: Icon(kind.$1,
                  size: 21, color: unread ? Colors.white : C.accent),
            ),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 3,
                  children: [
                    Row(spacing: 8, children: [
                      Expanded(
                        child: Text(x.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 15,
                                color: C.fg,
                                fontWeight: unread
                                    ? FontWeight.w600
                                    : FontWeight.w600)),
                      ),
                      Text(relativeTime(x.createdAt),
                          style: TextStyle(
                              color: unread ? C.accent : C.muted,
                              fontSize: 12,
                              fontWeight:
                                  unread ? FontWeight.w600 : FontWeight.w600)),
                      if (unread)
                        Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                                color: C.accent, shape: BoxShape.circle)),
                    ]),
                    if (x.body != null && x.body!.trim().isNotEmpty)
                      Text(x.body!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: C.muted, fontSize: 13, height: 1.35)),
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Row(spacing: 6, children: [
                        // Flexible + ellipsis: a long kind label
                        // ("Was assigned to you · now unassigned")
                        // overflowed narrow phones; "Open chat ›" must stay.
                        Flexible(
                          child: Text(kind.$2,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  color: C.accent,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600)),
                        ),
                        if (x.conversationId != null) ...[
                          Text('·',
                              style: TextStyle(color: C.muted, fontSize: 11.5)),
                          Text('Open chat',
                              style: TextStyle(
                                  color: C.muted,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600)),
                          Icon(Icons.chevron_right,
                              size: 15, color: C.muted),
                        ],
                      ]),
                    ),
                  ]),
            ),
          ]),
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty();
  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, spacing: 10, children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                  color: C.accentSoft, shape: BoxShape.circle),
              child: Icon(Icons.notifications_none,
                  size: 34, color: C.accent),
            ),
            const SizedBox(height: 4),
            const Text('No notifications yet',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            Text('Assignments and @mentions show up here.',
                textAlign: TextAlign.center,
                style: TextStyle(color: C.muted, height: 1.4)),
          ]),
        ),
      );
}
