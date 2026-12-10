import 'package:converse360/core/inbox_logic.dart';
import 'package:converse360/core/models.dart';
import 'package:flutter_test/flutter_test.dart';

final now = DateTime.utc(2026, 11, 16, 12);
DateTime ago(int h) => now.subtract(Duration(hours: h));

Conversation conv({
  Channel channel = Channel.whatsapp,
  DateTime? inbound,
  String? agent,
  int unread = 0,
}) =>
    Conversation(
      id: 'c1',
      status: 'open',
      channel: channel,
      unreadCount: unread,
      assignedAgentId: agent,
      lastInboundAt: inbound,
    );

void main() {
  group('isReplyWindowOpen', () {
    test('open within 24h, closed after', () {
      expect(isReplyWindowOpen(conv(inbound: ago(23)), now: now), isTrue);
      expect(isReplyWindowOpen(conv(inbound: ago(25)), now: now), isFalse);
    });
    test('closed when the customer never wrote', () {
      expect(isReplyWindowOpen(conv(), now: now), isFalse);
    });
    test('never closes on the web widget', () {
      expect(
        isReplyWindowOpen(conv(channel: Channel.web, inbound: ago(500)),
            now: now),
        isTrue,
      );
    });
    test('missing channel in JSON is WhatsApp', () {
      final c = Conversation.fromJson({
        'id': 'x',
        'last_inbound_at': ago(30).toIso8601String(),
      });
      expect(c.channel, Channel.whatsapp);
      expect(isReplyWindowOpen(c, now: now), isFalse);
    });
  });

  test('filters', () {
    expect(matchesFilter(conv(agent: 'u1'), InboxFilter.mine, 'u1'), isTrue);
    expect(matchesFilter(conv(agent: 'u2'), InboxFilter.mine, 'u1'), isFalse);
    expect(matchesFilter(conv(), InboxFilter.unassigned, 'u1'), isTrue);
    expect(matchesFilter(conv(unread: 2), InboxFilter.unread, 'u1'), isTrue);
    expect(matchesFilter(conv(), InboxFilter.unread, 'u1'), isFalse);
  });

  test('contactName falls back name, phone, handle, Unknown', () {
    expect(contactName(const Contact(id: '1', name: ' Meera ', phone: '+91')),
        'Meera');
    expect(contactName(const Contact(id: '1', name: '', phone: '+91 98')),
        '+91 98');
    expect(contactName(const Contact(id: '1', igUsername: 'sana')), '@sana');
    expect(contactName(null), 'Unknown');
  });

  test('initials and relativeTime', () {
    expect(initials('Meera Kapoor'), 'MK');
    expect(initials('@sana'), 'S');
    expect(relativeTime(ago(3), now: now), '3h');
    expect(relativeTime(now, now: now), 'now');
  });

  test('timeAgo reads as a phrase (QA-17)', () {
    final n = DateTime(2026, 12, 10, 12);
    expect(timeAgo(n, now: n), 'just now');
    expect(timeAgo(n.subtract(const Duration(hours: 3)), now: n), '3h ago');
    expect(timeAgo(DateTime(2026, 11, 18), now: n), 'on 18 Nov');
    expect(relativeTime(DateTime(2026, 11, 18), now: n), '18 Nov');
    expect(timeAgo(null), '');
  });

  test('assignment notification follows the chat now (QA-09)', () {
    expect(assignmentLabel('me', 'me', known: true), 'Assigned to you');
    expect(assignmentLabel(null, 'me', known: true),
        'Was assigned to you · now unassigned');
    expect(assignmentLabel('you', 'me', known: true),
        'Was assigned to you · now reassigned');
    expect(assignmentLabel(null, 'me', known: false), 'Was assigned to you');
  });

  test('chat day separators (QA-19)', () {
    final n = DateTime(2026, 12, 10, 15); // a Thursday
    expect(chatDayLabel(DateTime(2026, 12, 10, 9), now: n), 'Today');
    expect(chatDayLabel(DateTime(2026, 12, 9, 23), now: n), 'Yesterday');
    expect(chatDayLabel(DateTime(2026, 12, 7), now: n), 'Monday');
    expect(chatDayLabel(DateTime(2026, 11, 18), now: n), '18 Nov');
    expect(chatDayLabel(DateTime(2025, 11, 18), now: n), '18 Nov 2025');
    expect(sameDay(DateTime(2026, 12, 9, 23, 59), DateTime(2026, 12, 9, 0, 1)), isTrue);
  });

  test('contact source and closed-window wording (QA-20, QA-32)', () {
    expect(contactSourceLabel('facebook_lead'), 'Facebook lead form');
    expect(contactSourceLabel('whatsapp'), 'WhatsApp');
    expect(contactSourceLabel('something_new'), 'Something new');
    expect(closedWindowNotice(Channel.instagram).contains('template'), isFalse);
    expect(closedWindowNotice(Channel.whatsapp).contains('template'), isTrue);
  });
}
