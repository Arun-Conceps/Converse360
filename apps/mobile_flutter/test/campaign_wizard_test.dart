import 'package:flutter_test/flutter_test.dart';
import 'package:converse360/core/broadcast_compose.dart';

void main() {
  group('parseMoneyToMinor', () {
    test('reads rupees and paise', () {
      expect(parseMoneyToMinor('1500'), 150000);
      expect(parseMoneyToMinor('1,500.5'), 150050);
      expect(parseMoneyToMinor('0.86'), 86);
      expect(parseMoneyToMinor('  '), isNull);
    });
    test('refuses nonsense and zero', () {
      expect(() => parseMoneyToMinor('12.345'), throwsFormatException);
      expect(() => parseMoneyToMinor('abc'), throwsFormatException);
      expect(() => parseMoneyToMinor('0'), throwsFormatException);
    });
  });

  test('formatMinor groups thousands', () {
    expect(formatMinor(150050, 'INR'), '₹1,500.50');
    expect(formatMinor(86, 'INR'), '₹0.86');
    expect(formatMinor(123456789, 'USD'), 'USD 1,234,567.89');
  });

  test('objective wire values match migration 115', () {
    expect(Objective.values.map((o) => o.wire).toList(), [
      'promotion',
      'announcement',
      'reminder',
      're_engagement',
      'other',
    ]);
    expect(Objective.fromWire('re_engagement'), Objective.reEngagement);
    expect(Objective.fromWire('nope'), isNull);
  });

  group('Preflight', () {
    test('a clean preflight has no blockers', () {
      final p = Preflight.fromJson({
        'matched': 120,
        'excluded_no_phone': 5,
        'excluded_opted_out': 10,
        'duplicates_removed': 5,
        'eligible': 100,
        'rate_minor': 86,
        'currency': 'INR',
        'estimated_cost_minor': 8600,
        'needs_approval': true,
        'sender': {'phone_number_id': '123', 'status': 'connected'},
      });
      expect(p.eligible, 100);
      expect(p.needsApproval, isTrue);
      expect(p.blockers, isEmpty);
    });

    test('lists every reason the server would refuse', () {
      final p = Preflight.fromJson({
        'eligible': 0,
        'over_max_recipients': true,
        'max_recipients': 50,
        'template_problem': 'Meta rejected this template.',
        'spend_refusal': 'Above your spend cap.',
        'sender': null,
      });
      expect(p.blockers, hasLength(5));
      expect(p.blockers.first, contains('not connected'));
    });
  });

  test('wizard fields reach the request body only when set', () {
    const t = ComposeTemplate(name: 'promo', language: 'en', body: 'Hi');
    final bare = buildBroadcastBody(
      name: 'x',
      template: t,
      audience: const AudiencePick(AudienceKind.all),
      fills: const {},
    );
    expect(bare.containsKey('objective'), isFalse);
    expect(bare.containsKey('spend_cap_minor'), isFalse);
    final full = buildBroadcastBody(
      name: 'x',
      template: t,
      audience: const AudiencePick(AudienceKind.all),
      fills: const {},
      objective: Objective.reminder,
      spendCapMinor: 5000,
      approverId: 'u2',
    );
    expect(full['objective'], 'reminder');
    expect(full['spend_cap_minor'], 5000);
    expect(full['approver_id'], 'u2');
  });
}
