import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'api.dart';

/// The one way a failure is put into words on the phone. Screens used to
/// print `'$e'`, so a dropped connection read "ClientException with
/// SocketException: Failed host lookup: 'api…'" and a Postgres error showed
/// its code and hint. An API sentence written for people is kept; anything
/// that reads like a stack trace, a JSON array or a status code is not.
String friendlyError(Object e) {
  if (e is SocketException ||
      e is http.ClientException ||
      e is TimeoutException ||
      e is HandshakeException) {
    return 'No connection. Check your internet and try again.';
  }
  if (e is ApiException) {
    if (e.status == 401) return 'Your session has ended. Sign in again.';
    if (e.status == 429) {
      return 'Too many requests. Wait a moment and try again.';
    }
    if (e.status >= 500) {
      return 'The server had a problem. Try again in a moment.';
    }
    if (readableSentence(e.message)) return e.message;
    if (e.status == 403) return 'You do not have access to this.';
    if (e.status == 404) return 'This is no longer available.';
    return _generic;
  }
  if (e is AuthException) {
    return readableSentence(e.message)
        ? e.message
        : 'Your session has ended. Sign in again.';
  }
  if (e is PostgrestException) {
    final m = e.message.toLowerCase();
    if (m.contains('jwt') || e.code == 'PGRST301') {
      return 'Your session has ended. Sign in again.';
    }
    if (e.code == '42501') return 'You do not have access to this.';
    return _generic;
  }
  final s = e.toString().toLowerCase();
  if (s.contains('socketexception') ||
      s.contains('failed host lookup') ||
      s.contains('connection refused') ||
      s.contains('network is unreachable')) {
    return 'No connection. Check your internet and try again.';
  }
  return _generic;
}

const _generic = 'Something went wrong. Try again.';

/// A message a person could have written: short, not a JSON dump, not an
/// exception's toString, not a bare status line.
bool readableSentence(String m) {
  final t = m.trim();
  if (t.isEmpty || t.length > 220) return false;
  if (t.startsWith('[') || t.startsWith('{')) return false;
  if (RegExp(r'Exception|Error:|^Request failed \(\d+\)$|^Internal server error$',
          caseSensitive: false)
      .hasMatch(t)) {
    return false;
  }
  // A machine code such as "no_workspace" or "missing_capability".
  if (RegExp(r'^[a-z0-9_.]+$').hasMatch(t)) return false;
  return true;
}
