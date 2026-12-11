import 'package:flutter_test/flutter_test.dart';
import 'package:converse360/state/data_c2.dart';

void main() {
  test('a preset is stable within a day, so the provider key does not churn', () {
    final a = Period.week.span(DateTime(2026, 12, 9, 8));
    final b = Period.week.span(DateTime(2026, 12, 9, 23, 59));
    expect(a, b);
    expect(a.days, 7);
    expect(a.start, DateTime(2026, 12, 3));
    expect(a.end, DateTime(2026, 12, 10));
  });

  test('a custom range includes both picked days', () {
    final s = DateSpan.inclusive(DateTime(2026, 11, 1), DateTime(2026, 11, 30));
    expect(s.days, 30);
    // QA-23: a plain hyphen; the en dash drew as a bar on ColorOS.
    expect(s.label, '1/11 - 30/11');
    expect(DateSpan.inclusive(DateTime(2026, 11, 5), DateTime(2026, 11, 5)).label,
        '5/11');
  });

  test('trend buckets follow the range length and ignore outsiders', () {
    final day = Period.today.span(DateTime(2026, 12, 9, 12));
    final hours = trendBuckets(day, [
      DateTime(2026, 12, 9, 1),
      DateTime(2026, 12, 9, 22),
      DateTime(2026, 12, 8, 23), // yesterday: not counted
    ]);
    expect(hours.map((b) => b.value).toList(), [1, 0, 0, 0, 0, 1]);

    final fortnight = DateSpan.inclusive(DateTime(2026, 11, 1), DateTime(2026, 11, 10));
    expect(trendBuckets(fortnight, const []), hasLength(10));

    final quarter = DateSpan.inclusive(DateTime(2026, 9, 1), DateTime(2026, 11, 29));
    final blocks = trendBuckets(quarter, [DateTime(2026, 11, 29, 10)]);
    expect(blocks, hasLength(6));
    expect(blocks.fold<int>(0, (a, b) => a + b.value), 1);
  });

  test('CSV names its range and quotes text', () {
    final a = Analytics(
      span: DateSpan.inclusive(DateTime(2026, 11, 1), DateTime(2026, 11, 30)),
      conversations: 12,
      closed: 5,
      newContacts: 3,
      openNow: 7,
      byChannel: const {'whatsapp': 12},
      byAgent: const {'u1': 4},
      trend: const [Bar('1/11', 12)],
    );
    final csv = analyticsCsv(a, {'u1': 'Asha "A" K'});
    expect(csv, contains('range,from,2026-11-01'));
    expect(csv, contains('range,to (inclusive),2026-11-30'));
    expect(csv, contains('agent,"Asha ""A"" K",4'));
  });
}
