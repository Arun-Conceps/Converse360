import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/api.dart';
import '../core/inbox_logic.dart';
import '../state/drafts.dart';
import '../core/media_send.dart';
import '../core/mentions.dart';
import '../core/models.dart';
import '../core/models_more.dart';
import '../core/quick_replies.dart';
import '../core/theme.dart';
import '../state/auth.dart';
import '../state/data_ops.dart';
import '../state/data.dart';
import '../state/data_more.dart';
import '../state/data_c2.dart';
import '../ui/widgets.dart';
import '../core/errors.dart';

const _noteBg = Color(0xFFFBEFC9);
const _noteFg = Color(0xFF6B4A00);

String _preview(Message m) {
  if (m.contentText != null && m.contentText!.isNotEmpty) return m.contentText!;
  if (m.contentType == 'template') return 'Template: ${m.templateName ?? ''}';
  return '[${m.contentType}]';
}

String _tick(Message m) {
  if (m.fromCustomer) return '';
  return switch (m.status) {
    'read' => '✓✓ read',
    'delivered' => '✓✓',
    'failed' => '! failed',
    'sending' => '…',
    _ => '✓',
  };
}

enum _Mode { reply, note }

class _Item {
  _Item.message(Message this.message)
      : note = null,
        at = message.createdAt;
  _Item.note(ContactNote this.note)
      : message = null,
        at = note.createdAt;
  final Message? message;
  final ContactNote? note;
  final DateTime at;
}

class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({super.key, required this.conversationId});
  final String conversationId;
  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  final _text = TextEditingController();
  _Mode _mode = _Mode.reply;
  bool _busy = false;
  bool _marking = false;
  String? _error;

  String get _id => widget.conversationId;

  /// Unsent text survives leaving the chat, losing signal or the app
  /// being killed (A02). It only ever refills the box; nothing is sent.
  DraftSaver? _drafts;

  @override
  void initState() {
    super.initState();
    final accountId = ref.read(accountIdProvider);
    if (accountId != null) {
      _drafts = DraftSaver(accountId, _id);
      loadDraft(accountId, _id).then((d) {
        if (!mounted || d == null || _text.text.isNotEmpty) return;
        _text.value = TextEditingValue(
          text: d,
          selection: TextSelection.collapsed(offset: d.length),
        );
        _toast('Restored your unsent draft');
      });
    }
    _text.addListener(_onTextChanged);
  }

  void _onTextChanged() => _drafts?.changed(_text.text);

  @override
  void dispose() {
    _text.removeListener(_onTextChanged);
    _drafts?.flush();
    _text.dispose();
    super.dispose();
  }

  void _toast(String m) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  // Opening a thread reads it. Guarded by `_marking` and unreadCount > 0, so it
  // cannot loop: once the count is 0 no further UPDATE is issued.
  void _markReadIfNeeded(Conversation? c) {
    final accountId = ref.read(accountIdProvider);
    if (c == null || accountId == null || c.unreadCount == 0 || _marking) return;
    _marking = true;
    scheduleMicrotask(() async {
      try {
        await markConversationRead(accountId, _id);
        ref.invalidate(conversationsProvider);
        // N-05: Team's open/resolved counts read the same rows.
        ref.invalidate(assignmentLoadProvider);
      } finally {
        _marking = false;
      }
    });
  }

  Future<void> _submit(Conversation c, List<Mentionable> mentionables) async {
    final body = _text.text.trim();
    if (body.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_mode == _Mode.note) {
        final contactId = c.contact?.id;
        final accountId = ref.read(accountIdProvider);
        final userId = ref.read(authProvider).userId;
        if (contactId == null || accountId == null || userId == null) {
          throw 'This conversation has no contact to attach a note to.';
        }
        await addNote(
          accountId: accountId,
          contactId: contactId,
          userId: userId,
          text: body,
          mentionedUserIds: extractMentionedIds(body, mentionables),
          conversationId: _id,
        );
        ref.invalidate(contactNotesProvider(contactId));
      } else {
        await ref.read(apiProvider).request('POST', sendPath[c.channel]!, body: {
          'conversation_id': _id,
          'message_type': 'text',
          'content_text': body,
        });
        ref.invalidate(messagesProvider(_id));
      }
      _text.clear();
    } catch (e) {
      if (mounted) setState(() => _error = '$e Tap send to retry.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Pick -> upload to chat-media -> send. The text box, if filled, becomes the
  /// caption (documents and images only; Meta rejects it on audio).
  Future<void> _attach(Conversation c, MediaSource source) async {
    final accountId = ref.read(accountIdProvider);
    if (accountId == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final media = await pickAndUploadMedia(source, accountId);
      if (media == null) return;
      final caption = _text.text.trim();
      await ref.read(apiProvider).request('POST', sendPath[c.channel]!, body: {
        'conversation_id': _id,
        'message_type': media.kind,
        'media_url': media.url,
        if (media.kind == 'document') 'filename': media.fileName,
        if (caption.isNotEmpty &&
            (media.kind == 'image' || media.kind == 'document'))
          'content_text': caption,
      });
      ref.invalidate(messagesProvider(_id));
      _text.clear();
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _attachSheet(Conversation c) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final o in const [
            (Icons.photo_library_outlined, 'Photo from gallery', MediaSource.gallery),
            (Icons.photo_camera_outlined, 'Take a photo', MediaSource.camera),
            (Icons.insert_drive_file_outlined, 'Document', MediaSource.document),
          ])
            ListTile(
              leading: Icon(o.$1, color: C.accent),
              title: Text(o.$2),
              onTap: () {
                Navigator.pop(ctx);
                _attach(c, o.$3);
              },
            ),
        ]),
      ),
    );
  }

  Future<void> _setStatus(String status) async {
    final accountId = ref.read(accountIdProvider);
    if (accountId == null) return;
    try {
      await setConversationStatus(accountId, _id, status);
      ref.invalidate(conversationProvider(_id));
      ref.invalidate(conversationsProvider);
      // N-05: Team's open/resolved counts read the same rows.
      ref.invalidate(assignmentLoadProvider);
      _toast(status == 'closed' ? 'Marked resolved' : 'Reopened');
    } catch (e) {
      _toast('Could not change the status');
    }
  }

  Future<void> _pickPriority(String current) async {
    final chosen = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('Priority',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          ),
          for (final p in priorities.reversed)
            ListTile(
              leading: Icon(
                  p == current ? Icons.radio_button_checked : Icons.radio_button_off,
                  color: C.accent),
              title: Text(priorityLabel(p)),
              subtitle: p == 'urgent'
                  ? const Text("Pinned to the top of everyone's inbox")
                  : null,
              onTap: () => Navigator.pop(c, p),
            ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (chosen == null || chosen == current) return;
    final accountId = ref.read(accountIdProvider);
    if (accountId == null) return;
    try {
      await setConversationPriority(accountId, _id, chosen);
      ref.invalidate(conversationProvider(_id));
      ref.invalidate(conversationsProvider);
      // N-05: Team's open/resolved counts read the same rows.
      ref.invalidate(assignmentLoadProvider);
      _toast('Priority: ${priorityLabel(chosen)}');
    } catch (e) {
      _toast('Could not change the priority');
    }
  }

  /// Migration 117: hand the chat to another team. For someone whose inbox
  /// is scoped, the chat may leave their view, so the screen closes.
  Future<void> _pickDepartment(String? current) async {
    final List<Department> depts;
    try {
      depts = await ref.read(departmentsProvider.future);
    } catch (_) {
      _toast('Could not load departments');
      return;
    }
    if (!mounted) return;
    if (depts.isEmpty) {
      _toast('No departments yet. An admin can add them under Team & access.');
      return;
    }
    const shared = '__shared__';
    final chosen = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('Move to department',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            ),
            ListTile(
              leading: Icon(
                  current == null ? Icons.radio_button_checked : Icons.radio_button_off,
                  color: C.accent),
              title: const Text('Shared queue'),
              subtitle: const Text('Visible to every department'),
              onTap: () => Navigator.pop(c, shared),
            ),
            for (final d in depts)
              ListTile(
                leading: Icon(
                    d.id == current ? Icons.radio_button_checked : Icons.radio_button_off,
                    color: C.accent),
                title: Text(d.name),
                onTap: () => Navigator.pop(c, d.id),
              ),
            const SizedBox(height: 8),
          ]),
        ),
      ),
    );
    if (chosen == null) return;
    final target = chosen == shared ? null : chosen;
    if (target == current) return;
    final accountId = ref.read(accountIdProvider);
    if (accountId == null) return;
    try {
      await setConversationDepartment(accountId, _id, target);
      ref.invalidate(conversationsProvider);
      // N-05: Team's open/resolved counts read the same rows.
      ref.invalidate(assignmentLoadProvider);
      ref.invalidate(departmentsProvider);
      final name = target == null
          ? 'the shared queue'
          : depts.firstWhere((d) => d.id == target).name;
      final role = ref.read(authProvider).workspace?.role;
      if (role == 'owner' || role == 'admin') {
        ref.invalidate(conversationProvider(_id));
        _toast('Moved to $name');
      } else if (mounted) {
        _toast('Moved to $name');
        Navigator.of(context).maybePop();
      }
    } catch (e) {
      _toast('Could not move the conversation');
    }
  }

  Future<void> _assign(String? userId) async {
    final accountId = ref.read(accountIdProvider);
    if (accountId == null) return;
    try {
      await assignConversation(accountId, _id, userId);
      ref.invalidate(conversationProvider(_id));
      ref.invalidate(conversationsProvider);
      // N-05: Team's open/resolved counts read the same rows.
      ref.invalidate(assignmentLoadProvider);
      _toast(userId == null ? 'Unassigned' : 'Assigned');
    } catch (e) {
      _toast('Could not assign');
    }
  }

  /// AI draft: fills the composer and nothing more. Sending stays a
  /// separate, explicit tap (handoff A02: agent confirmation).
  Future<void> _aiDraft() async {
    _toast('Drafting…');
    try {
      final text = await aiDraft(ref.read(apiProvider), _id);
      if (!mounted) return;
      setState(() {
        _mode = _Mode.reply;
        _text.text = text;
        _text.selection = TextSelection.collapsed(offset: text.length);
      });
      _toast('Draft ready. Review it, then send.');
    } on ApiException catch (e) {
      _toast(e.message);
    } catch (_) {
      _toast('Could not draft a reply');
    }
  }

  /// CSAT: sends Great / Okay / Poor buttons; the tap is recorded by the
  /// database (migration 112), so nothing here waits for it.
  Future<void> _askRating() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Ask for a rating?'),
        content: const Text(
            'The customer gets a message with three buttons: Great, Okay, Poor. '
            'Their answer counts towards your CSAT.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: C.accent),
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Send')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await requestCsat(ref.read(apiProvider), _id);
      _toast('Rating request sent');
    } on ApiException catch (e) {
      _toast(e.message);
    } catch (_) {
      _toast('Could not send the rating request');
    }
  }

  Future<void> _pickAssignee() async {
    final members = (await ref.read(membersProvider.future))
        .where((m) => m.takesChats)
        .toList();
    if (!mounted) return;
    final chosen = await showModalBottomSheet<String>(
      context: context,
      builder: (_) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          const Padding(
              padding: EdgeInsets.all(16),
              child: Text('Assign to',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
          for (final m in members)
            ListTile(
              leading: AppAvatar(m.displayName, size: 34),
              title: Text(m.displayName),
              onTap: () => Navigator.pop(context, m.userId),
            ),
        ]),
      ),
    );
    if (chosen != null) await _assign(chosen);
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    final conv = ref.watch(conversationProvider(_id));
    final msgs = ref.watch(messagesProvider(_id));
    final members = ref.watch(membersProvider).value ?? const <TeamMember>[];
    final membersLoaded = ref.watch(membersProvider).hasValue;
    final replies = ref.watch(quickRepliesProvider).value ?? const <QuickReply>[];
    final c = conv.value;
    final contactId = c?.contact?.id;
    final notes = (contactId == null
            ? null
            : ref.watch(contactNotesProvider(contactId)).value) ??
        const <ContactNote>[];
    _markReadIfNeeded(c);

    final mentionables = buildMentionables([
      for (final m in members) (userId: m.userId, fullName: m.fullName, email: m.email)
    ]);
    final nameOf = {for (final m in members) m.userId: m.displayName};

    // Viewers read; agents and above write (same line the composer draws on web).
    final canWrite = auth.workspace?.role != 'viewer';
    // N-08: until this chat's own row loads, name it from the Inbox row the
    // person just tapped, so the header does not flash "Unknown". Read, not
    // watched: it is a seed for one frame, not a second subscription.
    final shown = c ??
        ref
            .read(conversationsProvider)
            .value
            ?.where((x) => x.id == _id)
            .firstOrNull;
    final name = shown == null ? '' : contactName(shown.contact);
    // N-07: the department the chat is routed to, as on its Inbox row (C2-11).
    final deptName = c?.departmentId == null
        ? null
        : (ref.watch(departmentsProvider).value ?? const <Department>[])
            .where((d) => d.id == c!.departmentId)
            .firstOrNull
            ?.name;
    final windowOpen = c != null && isReplyWindowOpen(c);
    // A note sends nothing, so the 24-hour window does not gate it.
    final inputEnabled = canWrite && (_mode == _Mode.note || windowOpen);

    final items = <_Item>[
      for (final m in msgs.value ?? const <Message>[]) _Item.message(m),
      for (final n in notes) _Item.note(n),
    ]..sort((a, b) => b.at.compareTo(a.at)); // newest first

    // Suggestions above the composer.
    final slash = _mode == _Mode.reply ? triggerQuery(_text.text) : null;
    final quick = slash == null ? const <QuickReply>[] : filterQuickReplies(replies, slash);
    final caret = _text.selection.baseOffset;
    final mq = _mode == _Mode.note && caret >= 0 ? findMentionQuery(_text.text, caret) : null;
    final mentionOptions =
        mq == null ? const <Mentionable>[] : filterMentionables(mentionables, mq.query);

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
            tooltip: 'Back',
            icon: const Icon(Icons.chevron_left, size: 28),
            onPressed: () => context.canPop() ? context.pop() : context.go('/inbox')),
        titleSpacing: 0,
        // Tap the person to see who they are (contact details).
        title: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: c?.contact == null
              ? null
              : () => context.push('/contact/${c!.contact!.id}'),
          child: Row(spacing: 10, children: [
          AppAvatar(name, size: 38, channel: c?.channel),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              Text(
                  c == null
                      ? ''
                      : '${channelName(c.channel)}${deptName == null ? '' : ' · $deptName'} · ${c.assignedAgentId == null ? 'Unassigned' : c.assignedAgentId == auth.userId ? 'Assigned to you' : 'Assigned: ${nameOf[c.assignedAgentId] ?? 'teammate'}'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 12, color: C.muted, fontWeight: FontWeight.w400)),
            ]),
          ),
        ]),
        ),
        actions: [
          Pill(c?.isClosed == true ? 'Closed' : 'Open',
              tone: c?.isClosed == true ? PillTone.plain : PillTone.ok),
          if (canWrite && c != null)
            PopupMenuButton<String>(
              tooltip: 'Chat options',
              onSelected: (v) {
                switch (v) {
                  case 'status':
                    _setStatus(c.isClosed ? 'open' : 'closed');
                  case 'me':
                    _assign(auth.userId);
                  case 'pick':
                    _pickAssignee();
                  case 'none':
                    _assign(null);
                  case 'ai':
                    _aiDraft();
                  case 'csat':
                    _askRating();
                  case 'priority':
                    _pickPriority(c.priority);
                  case 'department':
                    _pickDepartment(c.departmentId);
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(value: 'status', child: Text(c.isClosed ? 'Reopen' : 'Mark resolved')),
                // QA-21: offer only what would change something.
                if (c.assignedAgentId != auth.userId)
                  const PopupMenuItem(value: 'me', child: Text('Assign to me')),
                PopupMenuItem(
                    value: 'pick',
                    child: Text(c.assignedAgentId == null
                        ? 'Assign to…'
                        : 'Reassign to…')),
                if (c.assignedAgentId != null)
                  const PopupMenuItem(value: 'none', child: Text('Unassign')),
                PopupMenuItem(
                    value: 'priority',
                    child: Text('Priority: ${priorityLabel(c.priority)}')),
                const PopupMenuItem(
                    value: 'department', child: Text('Move to department…')),
                const PopupMenuDivider(),
                PopupMenuItem(
                    value: 'ai',
                    enabled: windowOpen,
                    child: const Text('AI draft a reply')),
                PopupMenuItem(
                    value: 'csat',
                    enabled: windowOpen,
                    child: const Text('Ask for a rating')),
              ],
            ),
        ],
      ),
      body: Column(children: [
        if (c != null && !windowOpen) BannerStrip(closedWindowNotice(c.channel)),
        Expanded(
          child: msgs.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => EmptyState('Could not load messages', hint: friendlyError(e)),
            data: (_) => items.isEmpty
                ? const EmptyState('No messages yet')
                : ListView.separated(
                    reverse: true,
                    padding: const EdgeInsets.all(12),
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: (_, i) {
                      final it = items[i];
                      final bubble = it.note != null
                          ? _NoteBubble(
                              note: it.note!,
                              author: nameOf[it.note!.userId] ??
                                  (membersLoaded ? 'Former teammate' : ''),
                              mentionables: mentionables)
                          : _Bubble(it.message!);
                      // Newest first and reversed, so items[i + 1] is the
                      // one drawn ABOVE this: a new day starts here when
                      // that one is from another day (or there is none).
                      final startsDay = i == items.length - 1 ||
                          !sameDay(items[i + 1].at, it.at);
                      if (!startsDay) return bubble;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [_DaySeparator(chatDayLabel(it.at)), bubble],
                      );
                    },
                  ),
          ),
        ),
        if (quick.isNotEmpty)
          _Suggestions(children: [
            for (final r in quick)
              ListTile(
                dense: true,
                title: Text('/${r.shortcut}', style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text(r.body, maxLines: 1, overflow: TextOverflow.ellipsis),
                onTap: () {
                  // Dropped into the box, editable, before anything is sent.
                  final filled =
                      fillQuickReply(r.body, name: c?.contact?.name, phone: c?.contact?.phone);
                  _text.value = TextEditingValue(
                      text: filled, selection: TextSelection.collapsed(offset: filled.length));
                  final accountId = ref.read(accountIdProvider);
                  if (accountId != null) {
                    bumpQuickReplyUse(accountId, r)
                        .then((_) => ref.invalidate(quickRepliesProvider));
                  }
                  setState(() {});
                },
              ),
          ]),
        if (mentionOptions.isNotEmpty)
          _Suggestions(children: [
            for (final m in mentionOptions)
              ListTile(
                dense: true,
                leading: AppAvatar(m.name, size: 28),
                title: Text(m.name),
                onTap: () {
                  final r = applyMention(_text.text, mq!.start, caret, m.name);
                  _text.value = TextEditingValue(
                      text: r.text, selection: TextSelection.collapsed(offset: r.caret));
                  setState(() {});
                },
              ),
          ]),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
            child: Align(
                alignment: Alignment.centerLeft,
                child: Text(_error!, style: TextStyle(color: C.bad))),
          ),
        if (!canWrite)
          const BannerStrip('You have read-only access in this workspace.')
        else
          SafeArea(
            top: false,
            child: Container(
              color: C.surface,
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
              child: Column(children: [
                Row(spacing: 4, children: [
                  for (final m in _Mode.values)
                    ChoiceChip(
                      label: Text(m == _Mode.reply ? 'Reply' : 'Internal note'),
                      selected: _mode == m,
                      showCheckmark: false,
                      selectedColor: m == _Mode.note ? _noteBg : C.accentSoft,
                      labelStyle: TextStyle(
                          fontSize: 12,
                          color: _mode == m ? (m == _Mode.note ? _noteFg : C.accent) : C.muted),
                      shape: const StadiumBorder(side: BorderSide(color: Colors.transparent)),
                      onSelected: (_) => setState(() => _mode = m),
                    ),
                ]),
                Row(spacing: 6, crossAxisAlignment: CrossAxisAlignment.end, children: [
                  if (_mode == _Mode.reply)
                    // Always tappable: when sending is blocked, say WHY instead
                    // of a button that looks live and silently does nothing.
                    IconButton(
                      tooltip: 'Attach',
                      onPressed: _busy || c == null
                          ? null
                          : () {
                              if (!canWrite) {
                                _toast('You have read-only access in this workspace.');
                              } else if (!windowOpen) {
                                _toast(c.channel == Channel.instagram
                                    ? 'Photos can only be sent within 24 hours of the customer\'s last message.'
                                    : 'Photos and documents can only be sent within 24 hours '
                                        'of the customer\'s last message. Send an approved template instead.');
                              } else {
                                _attachSheet(c);
                              }
                            },
                      icon: Icon(Icons.attach_file,
                          color: inputEnabled ? C.accent : C.muted.withValues(alpha: 0.45)),
                    ),
                  Expanded(
                    // C2-16: named, not just hinted.
                    child: Semantics(
                      label: _mode == _Mode.note ? 'Internal note' : 'Message',
                      textField: true,
                      child: TextField(
                      controller: _text,
                      enabled: inputEnabled,
                      minLines: 1,
                      maxLines: 5,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        hintText: _mode == _Mode.note
                            ? 'Write a note, @mention a teammate'
                            : (windowOpen
                                ? 'Message, or / for quick replies'
                                : c?.channel == Channel.instagram
                                    ? 'Window closed: wait for the customer'
                                    : 'Window closed: template only'),
                        filled: true,
                        fillColor: _mode == _Mode.note
                            ? _noteBg
                            : (inputEnabled ? C.surface : C.surface2),
                        contentPadding:
                            const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(22),
                            borderSide: BorderSide(color: C.line)),
                        enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(22),
                            borderSide: BorderSide(color: C.line)),
                      ),
                    ),
                    ),
                  ),
                  IconButton.filled(
                    tooltip: _mode == _Mode.note ? 'Save note' : 'Send',
                    style: IconButton.styleFrom(
                        backgroundColor: C.accent, minimumSize: const Size(kHit, kHit)),
                    onPressed: !inputEnabled || _busy || _text.text.trim().isEmpty || c == null
                        ? null
                        : () => _submit(c, mentionables),
                    icon: _busy
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : Icon(_mode == _Mode.note ? Icons.sticky_note_2_outlined : Icons.send,
                            size: 18),
                  ),
                ]),
              ]),
            ),
          ),
      ]),
    );
  }
}

class _Suggestions extends StatelessWidget {
  const _Suggestions({required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
            color: C.surface, border: Border(top: BorderSide(color: C.line))),
        child: Column(mainAxisSize: MainAxisSize.min, children: children),
      );
}

class _Bubble extends StatelessWidget {
  const _Bubble(this.m);
  final Message m;
  @override
  Widget build(BuildContext context) {
    final mine = !m.fromCustomer;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.8),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 10),
          decoration: BoxDecoration(
            color: mine ? C.out : C.surface,
            borderRadius: BorderRadius.circular(12),
            border: mine ? null : Border.all(color: C.line),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            if (m.mediaUrl != null && m.mediaUrl!.startsWith('https://')) ...[
              if (m.contentType == 'image')
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.network(m.mediaUrl!,
                        width: 220,
                        semanticLabel: 'Image sent in the chat',
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => Text('Image unavailable',
                            style: TextStyle(color: C.muted))),
                  ),
                )
              else
                InkWell(
                  onTap: () => launchUrl(Uri.parse(m.mediaUrl!),
                      mode: LaunchMode.externalApplication),
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [
                      Icon(Icons.attach_file, size: 16, color: C.accent),
                      Text('Open ${m.contentType}',
                          style: TextStyle(
                              color: C.accent, decoration: TextDecoration.underline)),
                    ]),
                  ),
                ),
            ],
            Align(alignment: Alignment.centerLeft, child: Text(_preview(m))),
            Text(
              '${m.senderType == 'bot' ? 'AI agent · ' : ''}${DateFormat.jm().format(m.createdAt.toLocal())} ${_tick(m)}',
              style: TextStyle(fontSize: 10.5, color: m.status == 'failed' ? C.bad : C.muted),
            ),
          ]),
        ),
      ),
    );
  }
}

class _NoteBubble extends StatelessWidget {
  const _NoteBubble({required this.note, required this.author, required this.mentionables});
  final ContactNote note;
  final String author;
  final List<Mentionable> mentionables;
  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: _noteBg, borderRadius: BorderRadius.circular(12)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text.rich(TextSpan(
            style: const TextStyle(color: _noteFg),
            children: [
              const TextSpan(text: '📝 '),
              for (final s in splitMentions(note.text, mentionables))
                TextSpan(
                    text: s.text,
                    style: s.userId != null ? const TextStyle(fontWeight: FontWeight.w700) : null),
            ],
          )),
          const SizedBox(height: 2),
          Text(
              '$author · Internal note, only your team sees this · ${DateFormat.jm().format(note.createdAt.toLocal())}',
              style: const TextStyle(fontSize: 10.5, color: _noteFg)),
        ]),
      );
}

class _DaySeparator extends StatelessWidget {
  const _DaySeparator(this.label);
  final String label;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Center(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        decoration: BoxDecoration(
          color: C.surface2,
          borderRadius: BorderRadius.circular(99),
        ),
        child: Text(label,
            style: TextStyle(
                color: C.muted, fontSize: 12, fontWeight: FontWeight.w700)),
      ),
    ),
  );
}
