import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:converse360/core/broadcast_compose.dart';
import 'package:converse360/core/campaign_report.dart';
import 'package:converse360/core/models.dart';
import 'package:converse360/core/models_more.dart';
import 'package:converse360/screens/shell.dart';
import 'package:converse360/ui/widgets.dart';

/// What the 1.6.2 retest found still open.
void main() {
  test('QA-23: en dash, figure dash and minus are made safe too', () {
    expect(glyphSafe('1/11 – 30/11'), '1/11 - 30/11');
    expect(glyphSafe('− 0'), '- 0');
    expect(glyphSafe('a ‒ b — c ― d'), 'a - b - c - d');
    expect(glyphSafe('Sure - passing you'), 'Sure - passing you');

    final c = Conversation.fromJson({
      'id': 'c1',
      'last_message_text': 'Sure — passing you to Priya',
    });
    expect(c.lastMessageText, 'Sure - passing you to Priya');

    final t = ComposeTemplate.fromJson({
      'name': 'quote_followup',
      'body_text': 'adjust anything — shall I call?',
    });
    expect(t.body, 'adjust anything - shall I call?');
    expect(t.name, 'quote_followup', reason: 'sends use the name, untouched');
  });

  group('C2-02: a live filter that cannot match says why', () {
    const tagId = 'fa000008-0000-4000-8000-000000000008';

    test('the seeded shape: `operator` and a tag NAME', () {
      expect(
        segmentFilterProblem({
          'match': 'all',
          'rules': [
            {'field': 'tag', 'operator': 'has', 'value': 'Modular kitchen'},
          ],
        }),
        contains('matches nobody'),
      );
    });

    test('a tag name with a proper op', () {
      expect(
        segmentFilterProblem({
          'rules': [
            {'field': 'tag', 'op': 'has', 'value': 'Hot lead'},
          ],
        }),
        contains('names a tag'),
      );
    });

    test('no rules at all', () {
      expect(segmentFilterProblem({'rules': []}), contains('no rules'));
      expect(segmentFilterProblem(null), contains('no rules'));
    });

    test('usable rules are fine, as SQL would match them', () {
      expect(
        segmentFilterProblem({
          'rules': [
            {'field': 'tag', 'op': 'has', 'value': tagId},
          ],
        }),
        isNull,
      );
      expect(
        segmentFilterProblem({
          'rules': [
            {'field': 'email', 'op': 'is_set'},
          ],
        }),
        isNull,
      );
      // `any`: one bad tag rule does not empty the segment.
      expect(
        segmentFilterProblem({
          'match': 'any',
          'rules': [
            {'field': 'tag', 'op': 'has', 'value': 'Hot lead'},
            {'field': 'source', 'op': 'is', 'value': 'whatsapp'},
          ],
        }),
        isNull,
      );
    });
  });

  test('QA-08: a finished campaign accounts for every recipient', () {
    Broadcast b(String status, int total, int sent, int failed) => Broadcast(
          id: 'b',
          name: 'Monsoon offer',
          templateName: 't',
          status: status,
          total: total,
          sent: sent,
          delivered: sent,
          read: 0,
          replied: 0,
          failed: failed,
          createdAt: DateTime(2026, 12, 1),
        );
    expect(notSentOf(b('sent', 9, 8, 0)), 1);
    expect(notSentOf(b('sent', 9, 8, 1)), 0);
    expect(notSentOf(b('sending', 9, 3, 0)), 0, reason: 'still going out');
    expect(notSentOf(b('sent', 5, 6, 0)), 0, reason: 'never negative');
  });

  test('QA-28: Back steps to the previous tab, then Home, then asks', () {
    final h = BranchHistory()
      ..visit(Branch.home)
      ..visit(Branch.more)
      ..visit(Branch.contacts);
    expect(h.back(Branch.contacts), Branch.more);
    expect(h.back(Branch.more), Branch.home);
    expect(h.back(Branch.home), isNull);

    // Revisiting a tab moves it, so Back never ping-pongs.
    final g = BranchHistory()
      ..visit(Branch.home)
      ..visit(Branch.inbox)
      ..visit(Branch.contacts)
      ..visit(Branch.inbox);
    expect(g.visits, [Branch.home, Branch.contacts, Branch.inbox]);

    // Opened straight onto a tab (a notification): Back goes Home.
    final n = BranchHistory()..visit(Branch.inbox);
    expect(n.back(Branch.inbox), Branch.home);
  });

  testWidgets('C2-16: the search box itself carries its name', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SearchField(hint: 'Search name or phone', onChanged: (_) {}),
      ),
    ));
    final node = tester.getSemantics(find.byType(EditableText));
    expect(node.label, contains('Search name or phone'));
    expect(node.flagsCollection.isTextField, isTrue);
    handle.dispose();
  });
}
