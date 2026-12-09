import 'package:flutter_test/flutter_test.dart';
import 'package:converse360/core/models.dart';
import 'package:converse360/state/data_c2.dart';

void main() {
  test('member scope defaults to all and reads the department', () {
    final m = Member.fromJson({'user_id': 'u', 'role': 'agent'});
    expect(m.inboxScope, 'all');
    expect(m.departmentId, isNull);
    final s = Member.fromJson({
      'user_id': 'u',
      'role': 'agent',
      'inbox_scope': 'department',
      'department_id': 'd1',
    });
    expect(s.inboxScope, 'department');
    expect(s.departmentId, 'd1');
  });

  test('department counts parse and default to zero', () {
    final d = Department.fromJson(
        {'id': 'd', 'name': 'Sales', 'members': 3, 'open_conversations': 7});
    expect([d.members, d.openConversations], [3, 7]);
    expect(Department.fromJson({'id': 'd'}).members, 0);
  });

  test('a conversation without a department is in the shared queue', () {
    final c = Conversation.fromJson({'id': 'c', 'channel': 'whatsapp'});
    expect(c.departmentId, isNull);
    expect(Conversation.fromJson(
            {'id': 'c', 'channel': 'whatsapp', 'department_id': 'd'})
        .departmentId, 'd');
  });

  test('every scope has a label and a hint', () {
    for (final s in inboxScopes) {
      expect(inboxScopeLabel(s), isNotEmpty);
      expect(inboxScopeHint(s), isNotEmpty);
    }
  });
}
