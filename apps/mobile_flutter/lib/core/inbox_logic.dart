import 'models.dart';

const windowDuration = Duration(hours: 24);

/// Endpoint per channel. Same body shape on all three (apps/web message-thread).
const sendPath = {
  Channel.whatsapp: '/whatsapp/send',
  Channel.instagram: '/instagram/send',
  Channel.web: '/web/send',
};

/// Is a free-text reply allowed right now? WhatsApp and Instagram count 24h from
/// the customer's last message; the web widget has no window. Closed means
/// "template only", so the composer disables rather than sending and failing.
bool isReplyWindowOpen(Conversation c, {DateTime? now}) {
  if (c.channel == Channel.web) return true;
  final last = c.lastInboundAt;
  if (last == null) return false;
  return (now ?? DateTime.now()).difference(last) < windowDuration;
}

String contactName(Contact? c) {
  if (c == null) return 'Unknown';
  final n = c.name?.trim();
  if (n != null && n.isNotEmpty) return n;
  if (c.phone != null && c.phone!.isNotEmpty) return c.phone!;
  if (c.igUsername != null && c.igUsername!.isNotEmpty) {
    return '@${c.igUsername}';
  }
  return 'Unknown';
}

String initials(String name) {
  final parts = name
      .replaceFirst(RegExp(r'^@'), '')
      .split(RegExp(r'\s+'))
      .where((p) => p.isNotEmpty)
      .toList();
  if (parts.isEmpty) return '?';
  final a = parts[0][0].toUpperCase();
  return parts.length > 1 ? a + parts[1][0].toUpperCase() : a;
}

enum InboxFilter { mine, unassigned, all, unread, priority }

bool matchesFilter(Conversation c, InboxFilter f, String userId) => switch (f) {
      InboxFilter.mine => c.assignedAgentId == userId,
      InboxFilter.unassigned => c.assignedAgentId == null,
      InboxFilter.unread => c.unreadCount > 0,
      InboxFilter.priority => isHighPriority(c.priority),
      InboxFilter.all => true,
    };

/// Migration 116's values, most urgent last so `index` is the rank.
const priorities = ['low', 'normal', 'high', 'urgent'];

String priorityLabel(String p) => switch (p) {
      'low' => 'Low',
      'high' => 'High',
      'urgent' => 'Urgent',
      _ => 'Normal',
    };

bool isHighPriority(String p) => p == 'high' || p == 'urgent';

/// Urgent open threads first, everything else in the order it came
/// (most recent message first). A stable sort, so "urgent" only pins —
/// it never reshuffles the rest of the inbox.
List<Conversation> pinUrgent(List<Conversation> rows) {
  final urgent = [for (final c in rows) if (c.priority == 'urgent' && !c.isClosed) c];
  if (urgent.isEmpty) return rows;
  return [...urgent, for (final c in rows) if (!urgent.contains(c)) c];
}

String relativeTime(DateTime? t, {DateTime? now}) {
  if (t == null) return '';
  final s = (now ?? DateTime.now()).difference(t).inSeconds;
  if (s < 60) return 'now';
  if (s < 3600) return '${s ~/ 60}m';
  if (s < 86400) return '${s ~/ 3600}h';
  if (s < 604800) return '${s ~/ 86400}d';
  return shortDay(t);
}

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// "18 Nov" — the app's one short date (QA-20: "18/11" read as a fraction,
/// and as the 11th of the 18th month to anyone used to month-first dates).
String shortDay(DateTime t) {
  final l = t.toLocal();
  return '${l.day} ${_months[l.month - 1]}';
}

/// [relativeTime] as a phrase that reads in a sentence: "just now",
/// "5m ago", "on 18 Nov". Appending " ago" to [relativeTime] produced
/// "now ago" and "18/11 ago" (QA-17).
String timeAgo(DateTime? t, {DateTime? now}) {
  if (t == null) return '';
  final s = (now ?? DateTime.now()).difference(t).inSeconds;
  if (s < 60) return 'just now';
  if (s < 604800) return '${relativeTime(t, now: now)} ago';
  return 'on ${shortDay(t)}';
}

/// The label under an assignment notification, from where the chat stands
/// NOW (QA-09). The row is written once, when the chat is assigned to this
/// person, and never updated, so a bare "Assigned to you" stayed on chats
/// that had since been unassigned or handed to someone else.
/// [known] is false when the chat is not in this person's loaded inbox.
String assignmentLabel(String? assignee, String me, {required bool known}) {
  if (!known) return 'Was assigned to you';
  if (assignee == me) return 'Assigned to you';
  if (assignee == null) return 'Was assigned to you · now unassigned';
  return 'Was assigned to you · now reassigned';
}

/// The customer spoke last on an open chat: their message is newer than
/// anything we sent. THE definition of "waiting for a reply" on the phone —
/// Home, Tasks and the Inbox all use it (QA-13: Home used "has unread
/// messages", so a chat somebody had opened but not answered counted as
/// nobody waiting).
bool awaitingReply(Conversation c) {
  final inb = c.lastInboundAt, last = c.lastMessageAt;
  if (c.isClosed || inb == null) return false;
  return last == null || !inb.isBefore(last.subtract(const Duration(seconds: 2)));
}

/// What the composer says when the 24-hour window is closed, per channel.
/// QA-32: Instagram has no message templates, so telling an Instagram agent
/// to "send an approved template" pointed at something that does not exist.
String closedWindowNotice(Channel ch) => switch (ch) {
  Channel.instagram =>
    'The 24-hour window is closed. Instagram only allows a reply after the '
        'customer messages again. You can still leave a note.',
  _ =>
    'The 24-hour window is closed. Only an approved WhatsApp template can be '
        'sent. You can still leave a note.',
};

/// How a contact first arrived, in words (migration 056's vocabulary).
/// QA-20: the raw value ("whatsapp", "facebook_lead") was shown as-is.
String contactSourceLabel(String source) => switch (source) {
  'manual' => 'Added by hand',
  'import' => 'CSV import',
  'whatsapp' => 'WhatsApp',
  'instagram' => 'Instagram',
  'web' => 'Website chat',
  'form' => 'Form or booking',
  'facebook_lead' => 'Facebook lead form',
  'api' => 'API',
  'broadcast' => 'Campaign audience',
  _ => source.isEmpty
      ? 'Unknown'
      : source[0].toUpperCase() + source.substring(1).replaceAll('_', ' '),
};

const _weekdays = [
  'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday',
];

/// Same calendar day, in local time.
bool sameDay(DateTime a, DateTime b) {
  final x = a.toLocal(), y = b.toLocal();
  return x.year == y.year && x.month == y.month && x.day == y.day;
}

/// The separator above a day's messages in a chat (QA-19: without one,
/// "9:40 AM" under "6:15 PM" looked out of order when they were a day
/// apart). Today, Yesterday, a weekday within the week, else a date.
String chatDayLabel(DateTime t, {DateTime? now}) {
  final n = (now ?? DateTime.now()).toLocal();
  final l = t.toLocal();
  final days = DateTime(n.year, n.month, n.day)
      .difference(DateTime(l.year, l.month, l.day))
      .inDays;
  if (days <= 0) return 'Today';
  if (days == 1) return 'Yesterday';
  if (days < 7) return _weekdays[l.weekday - 1];
  return l.year == n.year ? shortDay(l) : '${shortDay(l)} ${l.year}';
}
