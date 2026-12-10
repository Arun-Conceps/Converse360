import 'package:converse360/core/inbox_logic.dart';
import 'package:converse360/core/models.dart';
import 'package:converse360/screens/c2/tasks_screen.dart';
import 'package:flutter_test/flutter_test.dart';

Conversation conv({
  String status = 'open',
  Channel channel = Channel.whatsapp,
  DateTime? inbound,
  DateTime? last,
}) =>
    Conversation(
      id: 'c',
      status: status,
      channel: channel,
      unreadCount: 0,
      lastInboundAt: inbound,
      lastMessageAt: last,
    );

void main() {
  group('agent follow-ups', () {
    final now = DateTime(2026, 12, 7, 12);

    test('customer spoke last means awaiting reply', () {
      final t = now.subtract(const Duration(hours: 1));
      expect(awaitingReply(conv(inbound: t, last: t)), isTrue);
      expect(
          awaitingReply(conv(inbound: t, last: t.add(const Duration(minutes: 5)))),
          isFalse);
      expect(awaitingReply(conv(inbound: t, last: t, status: 'closed')), isFalse);
      expect(awaitingReply(conv()), isFalse);
    });

    test('reply window counts down from the last inbound message', () {
      final left = windowLeft(
          conv(inbound: now.subtract(const Duration(hours: 21))), now);
      expect(left, const Duration(hours: 3));
      expect(
          windowLeft(conv(inbound: now.subtract(const Duration(hours: 25))), now),
          isNull);
      expect(windowLeft(conv(channel: Channel.web, inbound: now), now), isNull);
    });
  });
}
