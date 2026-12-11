import 'package:flutter_test/flutter_test.dart';
import 'package:converse360/core/models.dart';
import 'package:converse360/core/models_more.dart';
import 'package:converse360/state/data_ops.dart';

/// The four cycle-1 defects reopened against build 1.6.1.
void main() {
  test('QA-23: em dashes from the database never reach the screen', () {
    expect(glyphSafe('Festive catalogue — all contacts'),
        'Festive catalogue - all contacts');
    expect(glyphSafe('a ― b'), 'a - b');
    expect(glyphSafe('plain - text'), 'plain - text');
    expect(glyphSafeOrNull(null), isNull);

    final n = AppNotification.fromJson({
      'id': 'n1',
      'type': 'automation',
      'title': 'Site visit booked',
      'body': 'Neha Bansal — Thursday 4:00pm',
      'created_at': '2026-11-18T10:00:00Z',
    });
    expect(n.body, 'Neha Bansal - Thursday 4:00pm');

    final t = Template.fromJson({
      'id': 't1',
      'name': 'quote_follow_up',
      'status': 'APPROVED',
      'category': 'MARKETING',
      'body_text': 'adjust anything — shall I call?',
    });
    expect(t.body, 'adjust anything - shall I call?');
  });

  test('QA-34: urgency is capitalised, never the raw value', () {
    expect(ticketSeverityLabel('low'), 'Low');
    expect(ticketSeverityLabel('critical'), 'Critical');
    expect(ticketSeverityLabel('weird'), 'Weird');
  });
}
