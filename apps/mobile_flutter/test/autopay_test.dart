import 'package:converse360/core/autopay.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AutopayState', () {
    test('reads the API shape', () {
      final s = AutopayState.fromJson({
        'enabled': true,
        'status': 'active',
        'available': true,
        'unavailableReason': null,
        'planDisplayName': 'Starter',
        'billingCycle': 'monthly',
        'amountPaise': 30000,
        'nextChargeAt': '2027-01-05T00:00:00.000Z',
        'periodEndsAt': '2027-01-05T00:00:00.000Z',
      });
      expect(s.enabled, isTrue);
      expect(s.price, '₹300');
      expect(s.per, 'month');
      expect(s.summary, startsWith('Autopay is on. ₹300 will be charged'));
    });

    test('manual pay says when the paid period ends', () {
      final s = AutopayState.fromJson({
        'enabled': false,
        'status': 'off',
        'available': true,
        'periodEndsAt': '2027-01-05T12:00:00.000Z',
      });
      expect(s.summary, startsWith('Manual pay. Your current period ends on'));
      expect(s.canToggle, isTrue);
    });

    test('an unavailable workspace cannot switch on, but a mandate can always switch off', () {
      final off = AutopayState.fromJson({
        'enabled': false,
        'status': 'off',
        'available': false,
        'unavailableReason': 'Choose a plan first.',
      });
      expect(off.canToggle, isFalse);
      expect(off.summary, 'Choose a plan first.');

      final on = AutopayState.fromJson({
        'enabled': true,
        'status': 'active',
        'available': false,
      });
      expect(on.canToggle, isTrue);
    });

    test('formats Indian rupee amounts', () {
      expect(formatRupees(299900), '₹2,999');
      expect(formatRupees(150050), '₹1,500.5');
      expect(formatRupees(null), '');
    });
  });
}
