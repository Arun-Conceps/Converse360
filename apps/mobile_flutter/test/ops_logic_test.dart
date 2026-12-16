import 'package:flutter_test/flutter_test.dart';
import 'package:converse360/state/data_ops.dart';

void main() {
  test('fmtMinutes reads like a person would say it', () {
    expect(fmtMinutes(null), '0 min');
    expect(fmtMinutes(0.4), '< 1 min');
    expect(fmtMinutes(12.4), '12 min');
    expect(fmtMinutes(80), '1 h 20 min');
    expect(fmtMinutes(120), '2 h');
    expect(fmtMinutes(60 * 24 * 2 + 180), '2 d 3 h');
  });

  test('ticket status labels', () {
    expect(ticketStatusLabel('waiting_customer'), 'Waiting for you');
    expect(ticketStatusLabel('resolved'), 'Resolved');
  });
}
