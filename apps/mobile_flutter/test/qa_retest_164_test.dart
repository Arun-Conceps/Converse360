import 'dart:io';

import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:converse360/core/config.dart';
import 'package:converse360/core/http_client.dart';
import 'package:converse360/state/app_lock.dart';
import 'package:converse360/state/data_tools.dart';
import 'package:converse360/ui/c2.dart';

/// What the 1.6.4 retest found still open, plus its new findings.
void main() {
  group('QA-07 / N-11: app lock', () {
    final now = DateTime(2026, 12, 14, 12);

    test('a return after the grace period re-locks an unlocked app', () {
      expect(
        shouldRelock(
          enabled: true,
          locked: false,
          awayAt: now.subtract(const Duration(seconds: 70)),
          now: now,
        ),
        isTrue,
      );
    });

    test('a short trip away does not re-lock', () {
      expect(
        shouldRelock(
          enabled: true,
          locked: false,
          awayAt: now.subtract(const Duration(seconds: 10)),
          now: now,
        ),
        isFalse,
      );
    });

    test(
      'an app that is ALREADY locked is not re-locked, so no new prompt',
      () {
        // Cancel on the fingerprint prompt resumes the app. Treating that as a
        // fresh lock is what put the prompt straight back, for ever.
        expect(
          shouldRelock(
            enabled: true,
            locked: true,
            awayAt: now.subtract(const Duration(minutes: 5)),
            now: now,
          ),
          isFalse,
        );
      },
    );

    test('lock off, or no record of leaving: nothing happens', () {
      expect(
        shouldRelock(
          enabled: false,
          locked: false,
          awayAt: now.subtract(const Duration(minutes: 5)),
          now: now,
        ),
        isFalse,
      );
      expect(
        shouldRelock(enabled: true, locked: false, awayAt: null, now: now),
        isFalse,
      );
    });
  });

  test('1.6.5 retest: a call or pop-up over the app starts the away clock', () {
    expect(countsAsAway(AppLifecycleState.inactive), isTrue);
    expect(countsAsAway(AppLifecycleState.hidden), isTrue);
    expect(countsAsAway(AppLifecycleState.paused), isTrue);
    expect(countsAsAway(AppLifecycleState.resumed), isFalse);
    expect(countsAsAway(AppLifecycleState.detached), isFalse);
  });

  test('QA-23: names in the Audience, automation, flow and agent lists', () {
    final r = ToolRow(
      id: 's1',
      kind: 'segment',
      title: 'Hot leads — all channels',
      subtitle: 'Saved filter – updates',
    );
    expect(r.title, 'Hot leads - all channels');
    expect(r.subtitle, 'Saved filter - updates');
  });

  group('offline: requests have a deadline', () {
    test('an ordinary request gets the short deadline', () {
      final r = http.Request(
        'GET',
        Uri.parse('https://x.test/rest/v1/conversations'),
      );
      expect(DeadlineClient.deadlineFor(r), DeadlineClient.normal);
    });

    test('a file upload gets longer', () {
      final storage = http.Request(
        'POST',
        Uri.parse('https://x.test/storage/v1/object/chat-media/a.jpg'),
      );
      expect(DeadlineClient.deadlineFor(storage), DeadlineClient.transfer);
      final big = http.Request(
        'POST',
        Uri.parse('https://x.test/whatsapp/send'),
      )..bodyBytes = List.filled(300 * 1024, 0);
      expect(DeadlineClient.deadlineFor(big), DeadlineClient.transfer);
    });

    test('Riverpod does not retry a failed list by itself', () {
      expect(noAutoRetry(0, const SocketException('offline')), isNull);
      expect(noAutoRetry(3, Exception('x')), isNull);
    });
  });

  test('N-09: the version shown matches pubspec.yaml', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final v = RegExp(
      r'^version:\s*([0-9.]+)\+',
      multiLine: true,
    ).firstMatch(pubspec)!.group(1);
    expect(Config.appVersion, v);
  });

  test('N-10: a Campaign Manager is called that on My profile too', () {
    expect(
      ownRoleLabel('agent', campaignManager: true, campaignApprover: true),
      'Campaign Manager · Approver',
    );
    expect(
      ownRoleLabel('agent', campaignManager: false, campaignApprover: false),
      'Agent',
    );
    expect(
      ownRoleLabel('admin', campaignManager: true, campaignApprover: true),
      'Admin',
    );
    expect(ownRoleLabel('', campaignManager: true, campaignApprover: true), '');
  });
}
