import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'auth.dart';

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
  final had = p.containsKey(key);
  if (text.trim().isEmpty) {
    await p.remove(key);
  } else {
    // A draft is a few sentences, not a document.
    await p.setString(key, text.length > 4000 ? text.substring(0, 4000) : text);
  }
  if (had != p.containsKey(key)) draftsChanged.value++;
}

/// Bumped when a chat gains or loses a draft, so the inbox list can mark it.
final draftsChanged = ValueNotifier<int>(0);

/// Conversation ids in the active workspace that hold an unsent draft
/// (C2-20: a draft nobody can see from the list is a draft forgotten).
final draftConversationIdsProvider =
    FutureProvider.autoDispose<Set<String>>((ref) async {
  final accountId = ref.watch(accountIdProvider);
  void bump() => ref.invalidateSelf();
  draftsChanged.addListener(bump);
  ref.onDispose(() => draftsChanged.removeListener(bump));
  if (accountId == null) return const {};
  final p = await SharedPreferences.getInstance();
  final prefix = '$_prefix$accountId.';
  return {
    for (final k in p.getKeys())
      if (k.startsWith(prefix)) k.substring(prefix.length)
  };
});

Future<void> clearAllDrafts() async {
  final p = await SharedPreferences.getInstance();
  for (final k in p.getKeys().where((k) => k.startsWith(_prefix)).toList()) {
    await p.remove(k);
  }
  draftsChanged.value++;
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
