import 'package:converse360/core/campaign_report.dart';
import 'package:converse360/core/models_more.dart';
import 'package:converse360/state/app_lock.dart';
import 'package:converse360/state/auth.dart';
import 'package:converse360/state/data_c2.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_auth/local_auth.dart';

Broadcast b(
  String status, {
  int total = 10,
  int sent = 0,
  int delivered = 0,
  int read = 0,
  int replied = 0,
  int failed = 0,
  DateTime? at,
}) => Broadcast(
  id: status,
  name: status,
  templateName: 't',
  status: status,
  total: total,
  sent: sent,
  delivered: delivered,
  read: read,
  replied: replied,
  failed: failed,
  createdAt: DateTime(2026, 12, 9),
  scheduledAt: at,
);

void main() {
  group('campaign numbers (QA-08, QA-30)', () {
    test('only campaigns that went out are totalled', () {
      final t = CampaignTotals([
        b('sent', total: 10, sent: 9, delivered: 8, read: 4, replied: 1, failed: 1),
        b('rejected', total: 3),
        b('cancelled', total: 3),
        b('scheduled', total: 5),
      ]);
      expect(t.campaigns, 1);
      expect(t.recipients, 10);
      expect(t.delivered, 8);
      expect(t.notSent, 3);
    });

    test('a campaign cancelled while paused still counts what it sent', () {
      expect(wentOut(b('cancelled', sent: 4)), isTrue);
      expect(wentOut(b('cancelled')), isFalse);
      expect(wentOut(b('paused')), isTrue);
    });

    test('one percentage rule', () {
      expect(pctOf(8, 10), '80%');
      expect(pctOf(0, 0), 'N/A');
    });

    test('a list row says which date it shows', () {
      expect(campaignWhen(b('cancelled')), 'Cancelled · created 9 Dec');
      expect(campaignWhen(b('rejected')), 'Rejected · created 9 Dec');
      expect(campaignWhen(b('sent')), 'Sent 9 Dec');
      expect(campaignWhen(b('scheduled', at: DateTime(2026, 12, 31, 17, 15))),
          'Goes out 31 Dec, 5:15 PM');
    });
  });

  group('sign-in and password (QA-04, QA-05)', () {
    test('email format', () {
      expect(isValidEmail('name@company.com'), isTrue);
      expect(isValidEmail(' name@company.co.in '), isTrue);
      expect(isValidEmail('name@company'), isFalse);
      expect(isValidEmail('name company@x.com'), isFalse);
      expect(isValidEmail('admin'), isFalse);
    });

    test('new password rules match the web', () {
      expect(newPasswordProblem('short', 'short'), isNotNull);
      expect(newPasswordProblem('longenough', 'different'), isNotNull);
      expect(newPasswordProblem('samesame1', 'samesame1', current: 'samesame1'),
          isNotNull);
      expect(newPasswordProblem('longenough', 'longenough', current: 'old'), isNull);
    });
  });

  test('cancelling the fingerprint prompt is not "no fingerprint" (QA-07)', () {
    expect(lockResultFor(LocalAuthExceptionCode.userCanceled), LockResult.cancelled);
    expect(lockResultMessage(LockResult.cancelled, turningOn: true), isNull);
    expect(lockResultFor(LocalAuthExceptionCode.noBiometricsEnrolled),
        LockResult.notSetUp);
    expect(lockResultMessage(LockResult.notSetUp, turningOn: true),
        contains('Set up a fingerprint'));
  });

  group('team status follows presence (QA-15)', () {
    final now = DateTime(2026, 12, 10, 12);
    test('nobody checked in = offline, whatever they chose', () {
      expect(shownAvailabilityOf('online', null, suspended: false, now: now),
          'offline');
      expect(
          shownAvailabilityOf('online',
              now.subtract(const Duration(minutes: 5)),
              suspended: false, now: now),
          'offline');
    });
    test('present = their chosen status', () {
      final recent = now.subtract(const Duration(seconds: 20));
      expect(shownAvailabilityOf('online', recent, suspended: false, now: now),
          'online');
      expect(shownAvailabilityOf('busy', recent, suspended: false, now: now),
          'busy');
      expect(shownAvailabilityOf('online', recent, suspended: true, now: now),
          'offline');
    });
  });

  test('a teammate with no name shows their email (QA-14)', () {
    expect(const TeamMember(userId: 'u', fullName: '', email: 'a@b.com')
        .displayName, 'a@b.com');
    expect(const TeamMember(userId: 'u', fullName: '  Asha ').displayName, 'Asha');
    expect(const TeamMember(userId: 'u').displayName, 'Teammate');
  });
}
