import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

/// Unsent reply text, kept on the phone per conversation (C2.0 handoff
/// A02: "Offline: draft locally if permitted; do not claim delivery until
/// server confirms").
///
/// Only what the agent typed is stored — never a message, a contact or
/// anything the server sent — and every draft is wiped on sign-out, so
/// the next person on a shared phone does not inherit them. A draft is
/// never sent by itself: it only refills the box.
const _prefix = 'c360.draft.';

String draftKey(String accountId, String conversationId) =>
    '$_prefix$accountId.$conversationId';

Future<String?> loadDraft(String accountId, String conversationId) async {
  final p = await SharedPreferences.getInstance();
  return p.getString(draftKey(accountId, conversationId));
}

Future<void> saveDraft(
  String accountId,
  String conversationId,
  String text,
) async {
  final p = await SharedPreferences.getInstance();
  final key = draftKey(accountId, conversationId);
  if (text.trim().isEmpty) {
    await p.remove(key);
  } else {
    // A draft is a few sentences, not a document.
    await p.setString(key, text.length > 4000 ? text.substring(0, 4000) : text);
  }
}

Future<void> clearAllDrafts() async {
  final p = await SharedPreferences.getInstance();
  for (final k in p.getKeys().where((k) => k.startsWith(_prefix)).toList()) {
    await p.remove(k);
  }
}

/// Saves at most once per [delay] while typing.
class DraftSaver {
  DraftSaver(this.accountId, this.conversationId,
      {this.delay = const Duration(milliseconds: 600)});
  final String accountId, conversationId;
  final Duration delay;
  Timer? _t;
  String? _pending;

  void changed(String text) {
    _pending = text;
    _t?.cancel();
    _t = Timer(delay, flush);
  }

  Future<void> flush() async {
    _t?.cancel();
    final text = _pending;
    _pending = null;
    if (text != null) await saveDraft(accountId, conversationId, text);
  }

  Future<void> clear() async {
    _t?.cancel();
    _pending = null;
    await saveDraft(accountId, conversationId, '');
  }
}
