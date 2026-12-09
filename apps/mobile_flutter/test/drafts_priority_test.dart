import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:converse360/core/inbox_logic.dart';
import 'package:converse360/core/models.dart';
import 'package:converse360/state/drafts.dart';

Conversation conv(String id, {String priority = 'normal', String status = 'open'}) =>
    Conversation.fromJson({
      'id': id,
      'status': status,
      'channel': 'whatsapp',
      'unread_count': 0,
      'priority': priority,
    });

void main() {
  group('drafts', () {
    setUp(() => SharedPreferences.setMockInitialValues({'c360.theme': 'dark'}));

    test('are kept per workspace and conversation', () async {
      await saveDraft('acc1', 'c1', 'Hello there');
      expect(await loadDraft('acc1', 'c1'), 'Hello there');
      expect(await loadDraft('acc2', 'c1'), isNull);
    });

    test('an empty draft removes the entry', () async {
      await saveDraft('acc1', 'c1', 'x');
      await saveDraft('acc1', 'c1', '   ');
      expect(await loadDraft('acc1', 'c1'), isNull);
    });

    test('sign-out wipes every draft and nothing else', () async {
      await saveDraft('acc1', 'c1', 'a');
      await saveDraft('acc1', 'c2', 'b');
      await clearAllDrafts();
      final p = await SharedPreferences.getInstance();
      expect(p.getKeys(), {'c360.theme'});
    });

    test('the saver writes the last text after the pause', () async {
      final s = DraftSaver('acc1', 'c1', delay: const Duration(milliseconds: 10));
      s.changed('H');
      s.changed('Hi');
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(await loadDraft('acc1', 'c1'), 'Hi');
    });
  });

  group('priority', () {
    test('missing priority reads as normal', () {
      expect(
        Conversation.fromJson({'id': 'x', 'channel': 'whatsapp'}).priority,
        'normal',
      );
    });

    test('the Priority filter shows high and urgent only', () {
      expect(matchesFilter(conv('a', priority: 'high'), InboxFilter.priority, 'u'), isTrue);
      expect(matchesFilter(conv('b', priority: 'urgent'), InboxFilter.priority, 'u'), isTrue);
      expect(matchesFilter(conv('c'), InboxFilter.priority, 'u'), isFalse);
    });

    test('open urgent threads are pinned, the rest keep their order', () {
      final rows = [
        conv('1'),
        conv('2', priority: 'urgent'),
        conv('3', priority: 'high'),
        conv('4', priority: 'urgent', status: 'closed'),
      ];
      expect(pinUrgent(rows).map((c) => c.id).toList(), ['2', '1', '3', '4']);
    });
  });
}
