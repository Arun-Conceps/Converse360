import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/inbox_logic.dart';
import '../../core/models.dart';
import '../../core/theme.dart';
import '../../state/auth.dart';
import '../../state/data.dart';
import '../../ui/c2.dart';
import '../../ui/widgets.dart';
import '../../ui/notification_bell.dart';

/// The customer spoke last: their message is newer than anything we sent.
bool awaitingReply(Conversation c) {
  final inb = c.lastInboundAt, last = c.lastMessageAt;
  if (c.isClosed || inb == null) return false;
  return last == null || !inb.isBefore(last.subtract(const Duration(seconds: 2)));
}

/// Free-text replies stop at 24h; under 4h left is worth doing now.
Duration? windowLeft(Conversation c, DateTime now) {
  if (c.channel == Channel.web || c.lastInboundAt == null) return null;
  final left = windowDuration - now.difference(c.lastInboundAt!);
  return left.isNegative ? null : left;
}

/// A01 follow-ups. Derived from the inbox rather than a task table: every
/// item is a conversation that needs this agent, and opening it is the task.
class TasksScreen extends ConsumerWidget {
  const TasksScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(authProvider).userId;
    final convs = ref.watch(conversationsProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('My tasks'),
        actions: bellActions,
      ),
      body: TabPage(
        onRefresh: () => ref.refresh(conversationsProvider.future),
        children: [
          AsyncSection(
            convs,
            onRetry: () => ref.invalidate(conversationsProvider),
            data: (all) {
              final now = DateTime.now();
              final mine = all
                  .where((c) => c.assignedAgentId == me && !c.isClosed)
                  .toList();
              final closing = mine.where((c) {
                final l = windowLeft(c, now);
                return l != null && l.inHours < 4 && awaitingReply(c);
              }).toList();
              final reply = mine
                  .where((c) => awaitingReply(c) && !closing.contains(c))
                  .toList();
              final unassigned = all
                  .where((c) => c.assignedAgentId == null && !c.isClosed)
                  .take(10)
                  .toList();

              if (closing.isEmpty && reply.isEmpty && unassigned.isEmpty) {
                return const Padding(
                  padding: EdgeInsets.only(top: 40),
                  child: EmptyState('You are all caught up',
                      hint: 'Nothing assigned to you is waiting on a reply.'),
                );
              }
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                KpiGrid([
                  Kpi('${closing.length}', 'Reply window closing'),
                  Kpi('${reply.length}', 'Waiting on your reply'),
                ]),
                if (closing.isNotEmpty) ...[
                  const SectionLabel('Reply before the window closes'),
                  _TaskList(closing, now: now, urgent: true),
                ],
                if (reply.isNotEmpty) ...[
                  const SectionLabel('Awaiting your reply'),
                  _TaskList(reply, now: now),
                ],
                if (unassigned.isNotEmpty) ...[
                  const SectionLabel('Unassigned, open'),
                  _TaskList(unassigned, now: now),
                ],
                const SizedBox(height: 14),
                const Callout(
                    'After 24 hours without a customer message, WhatsApp and '
                    'Instagram allow only approved templates.'),
              ]);
            },
          ),
        ],
      ),
    );
  }
}

class _TaskList extends StatelessWidget {
  const _TaskList(this.items, {required this.now, this.urgent = false});
  final List<Conversation> items;
  final DateTime now;
  final bool urgent;
  @override
  Widget build(BuildContext context) => MenuGroup([
        for (final c in items)
          MenuRow(
            icon: Icons.chat,
            leading: AppAvatar(contactName(c.contact), channel: c.channel),
            title: contactName(c.contact),
            subtitle: [
              if (windowLeft(c, now) case final l?)
                '${l.inHours}h ${l.inMinutes % 60}m left to reply',
              c.lastMessageText ?? '',
            ].where((s) => s.isNotEmpty).join(' · '),
            trailing: urgent
                ? const Pill('Urgent', tone: PillTone.warn)
                : (c.unreadCount > 0
                    ? Pill('${c.unreadCount}', tone: PillTone.ok)
                    : Text(relativeTime(c.lastMessageAt),
                        style: TextStyle(color: C.muted, fontSize: 12))),
            onTap: () => context.push('/chat/${c.id}'),
          ),
      ]);
}
