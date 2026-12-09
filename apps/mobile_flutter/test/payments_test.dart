import 'package:flutter_test/flutter_test.dart';
import 'package:converse360/screens/c2/payments_screen.dart';

Payment pay(int minor, String currency, {String kind = 'plan'}) =>
    Payment.fromJson({
      'id': 'p$minor',
      'receipt_number': 'C360-202612-ABCD1234',
      'kind': kind,
      'description': 'GROWTH (monthly)',
      'amount_minor': minor,
      'currency': currency,
      'gateway': 'razorpay',
      'gateway_payment_id': 'pay_1',
      'paid_at': '2026-12-09T10:00:00Z',
      'period_start': '2026-12-09T10:00:00Z',
      'period_end': '2027-01-09T10:00:00Z',
    });

void main() {
  test('amounts are minor units, shown with paise', () {
    expect(pay(99900, 'INR').amount, '₹999.00');
  });

  test('totals never add one currency to another', () {
    expect(paymentTotals([pay(100, 'INR'), pay(250, 'INR'), pay(500, 'USD')]),
        {'INR': 350, 'USD': 500});
  });

  test('the shared receipt carries what an accountant needs', () {
    final t = pay(99900, 'INR').receiptText('Acme');
    for (final s in ['C360-202612-ABCD1234', 'Acme', '₹999.00', 'Razorpay', 'pay_1', 'Period:']) {
      expect(t, contains(s));
    }
    expect(t, contains('not a tax invoice'));
  });

  test('a credit top-up has no period line', () {
    final p = Payment.fromJson({
      'id': 'c',
      'kind': 'ai_credits',
      'amount_minor': 49900,
      'currency': 'INR',
      'paid_at': '2026-12-01T00:00:00Z',
    });
    expect(p.receiptText('Acme'), isNot(contains('Period:')));
  });
}
