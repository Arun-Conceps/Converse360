import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:converse360/core/api.dart';
import 'package:converse360/core/errors.dart';
import 'package:converse360/state/app_lock.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  group('friendlyError never shows a raw exception', () {
    test('offline', () {
      const offline = 'No connection. Check your internet and try again.';
      expect(friendlyError(const SocketException('Failed host lookup')), offline);
      expect(friendlyError(http.ClientException('SocketException: x')), offline);
      expect(friendlyError(TimeoutException('t')), offline);
      expect(friendlyError(Exception('SocketException: Failed host lookup')),
          offline);
    });

    test('API sentences are kept, machine text is not', () {
      expect(friendlyError(ApiException(400, 'Pick a template first.')),
          'Pick a template first.');
      expect(friendlyError(ApiException(500, 'Internal server error')),
          'The server had a problem. Try again in a moment.');
      expect(friendlyError(ApiException(400, '["name must be a string"]')),
          'Something went wrong. Try again.');
      expect(friendlyError(ApiException(403, 'missing_capability')),
          'You do not have access to this.');
      expect(friendlyError(ApiException(404, 'Request failed (404)')),
          'This is no longer available.');
      expect(friendlyError(ApiException(401, 'jwt expired')),
          'Your session has ended. Sign in again.');
    });

    test('Postgres errors are never printed', () {
      final r = friendlyError(const PostgrestException(
          message: 'permission denied for table contacts', code: '42501'));
      expect(r, 'You do not have access to this.');
      expect(friendlyError(StateError('Bad state: x')),
          'Something went wrong. Try again.');
    });
  });

  group('QA-07 lock screen explains itself', () {
    test('cancel says nothing, every failure says why', () {
      expect(unlockResultMessage(LockResult.ok), isNull);
      expect(unlockResultMessage(LockResult.cancelled), isNull);
      expect(unlockResultMessage(LockResult.lockedOut), contains('Too many'));
      expect(unlockResultMessage(LockResult.notSetUp), contains('Sign out'));
      expect(unlockResultMessage(LockResult.failed), contains('Tap Unlock'));
    });
  });
}
