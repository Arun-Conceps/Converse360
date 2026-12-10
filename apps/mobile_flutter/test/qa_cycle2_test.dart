import 'package:flutter_test/flutter_test.dart';
import 'package:converse360/screens/c2/credits_screen.dart' show creditBreakdown;
import 'package:converse360/state/app_lock.dart' show lockPrefKey;
import 'package:converse360/state/data_c2.dart';
import 'package:converse360/state/data_ops.dart';

/// Mobile QA cycle 2 (build 1.6.0) — the pure parts of the fixes.
void main() {
  test('C2-03: the credit line adds up to the balance', () {
    const c = Credits(
        balance: 1840,
        low: false,
        mode: 'platform',
        lifetimePurchased: 2500,
        lifetimeConsumed: 910);
    expect(creditBreakdown(c),
        '2,500 bought · 250 free or added by support · 910 used');
    const plain = Credits(
        balance: 1590,
        low: false,
        mode: 'platform',
        lifetimePurchased: 2500,
        lifetimeConsumed: 910);
    expect(creditBreakdown(plain), '2,500 bought · 910 used');
  });

  test('C2-06: the app lock is keyed by user', () {
    expect(lockPrefKey('a'), isNot(lockPrefKey('b')));
  });

  test('C2-09: a range is sent as local midnights, last day included', () {
    final r = (first: DateTime(2026, 11, 1), last: DateTime(2026, 11, 30));
    final q = Uri.splitQueryString(metricsRangeQuery(r));
    expect(DateTime.parse(q['since']!), DateTime(2026, 11, 1).toUtc());
    expect(DateTime.parse(q['until']!), DateTime(2026, 12, 1).toUtc());
    expect(metricsRangeDays(r), 30);
  });

  test('C2-08: the CSV carries service quality', () {
    final a = Analytics(
      span: DateSpan.inclusive(DateTime(2026, 11, 1), DateTime(2026, 11, 30)),
      conversations: 10,
      closed: 1,
      newContacts: 15,
      openNow: 6,
      byChannel: const {'whatsapp': 10},
      byAgent: const {},
      trend: const [],
    );
    const rt = ResponseTimes(
      days: 30,
      targetMinutes: 15,
      turns: 9,
      answered: 3,
      waiting: 6,
      byBot: 1,
      medianMinutes: 4.5,
      avgMinutes: 7,
      withinTargetPct: 67,
      byAgent: [AgentPace('u1', 'Asha', 2, 3)],
      definition: '',
    );
    const cs = CsatSummary(30, 4, 2, 4.0, 50, [], '');
    final csv = analyticsCsv(a, const {}, rt: rt, csat: cs);
    expect(csv, contains('service quality,unanswered in this period,6'));
    expect(csv, contains('service quality,median first response (minutes),4.5'));
    expect(csv, contains('response time by teammate,"Asha",3'));
    expect(csv, contains('csat,satisfied (%),50'));
    // Without them the file is what it was.
    expect(analyticsCsv(a, const {}), isNot(contains('service quality')));
  });
}
