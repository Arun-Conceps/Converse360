import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models.dart';
import 'auth.dart';
import 'data.dart';

class ContactDetail {
  const ContactDetail(this.contact, this.conversationId,
      {this.lastMessageAt, this.channel});
  final Contact contact;
  final String? conversationId;
  final DateTime? lastMessageAt;

  /// The latest conversation's channel — the truth when there is one.
  final Channel? channel;
}

/// One contact plus its most recent conversation (to open the chat).
/// Both reads name the workspace.
final contactDetailProvider =
    FutureProvider.autoDispose.family<ContactDetail, String>((ref, id) async {
  final accountId = ref.watch(accountIdProvider);
  if (accountId == null) throw StateError('No active workspace');
  final row = await sb
      .from('contacts')
      .select('id, phone, ig_username, name, company, email, web_visitor_id, source, created_at')
      .eq('account_id', accountId)
      .eq('id', id)
      .single();
  final conv = await sb
      .from('conversations')
      .select('id, channel, last_message_at')
      .eq('account_id', accountId)
      .eq('contact_id', id)
      .order('last_message_at', ascending: false, nullsFirst: false)
      .limit(1);
  final last = conv.isEmpty ? null : conv.first;
  return ContactDetail(
    Contact.fromJson(row),
    last?['id'] as String?,
    lastMessageAt: DateTime.tryParse('${last?['last_message_at']}'),
    channel: last == null ? null : channelFrom(last['channel']),
  );
});
