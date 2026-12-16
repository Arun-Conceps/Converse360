import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/inbox_logic.dart';
import '../core/models.dart';
import '../core/theme.dart';
import '../state/auth.dart';
import '../state/data.dart';
import '../state/data_c2.dart';
import '../state/drafts.dart';
import '../ui/c2.dart' show Callout;
import '../ui/widgets.dart';
import '../ui/notification_bell.dart';
import '../core/errors.dart';
import '../ui/polish.dart';

const _channelLabel = {
  Channel.whatsapp: 'WhatsApp',
  Channel.instagram: 'Instagram',
  Channel.web: 'Web chat',
};
const _filterLabel = {
  InboxFilter.mine: 'Mine',
  InboxFilter.unassigned: 'Unassigned',
  InboxFilter.all: 'All',
  InboxFilter.unread: 'Unread',
  InboxFilter.priority: 'Priority',
};

class InboxScreen extends ConsumerStatefulWidget {
  const InboxScreen({super.key});
  @override
  ConsumerState<InboxScreen> createState() => _InboxScreenState();
}

class _InboxScreenState extends ConsumerState<InboxScreen> {
  InboxFilter _filter = InboxFilter.all;
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    final convs = ref.watch(conversationsProvider);
    final drafts = ref.watch(draftConversationIdsProvider).value ?? const {};
    final depts = {
      for (final d
          in ref.watch(departmentsProvider).value ?? const <Department>[])
        d.id: d.name,
    };
    // C2-05: in landscape a fixed search box, chip row and app bar left room
    // for about half a chat. There, they scroll away with the list.
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;

    final header = <Widget>[
      SearchField(
        hint: 'Search chats',
        onChanged: (v) => setState(() => _q = v),
      ),
      // One swipeable line (product decision, replacing C2-17's Wrap). C2-17
      // was a scroller hiding "Priority" past the edge with nothing hinting
      // at it, so the right edge FADES: a cut-off chip under a fade reads as
      // "there is more this way".
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: ShaderMask(
          shaderCallback: (r) => const LinearGradient(
            colors: [Colors.white, Colors.white, Colors.transparent],
            stops: [0, 0.88, 1],
          ).createShader(r),
          blendMode: BlendMode.dstIn,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(14, 0, 32, 0),
            child: Row(
          spacing: 6,
          children: [
            for (final f in InboxFilter.values)
              Semantics(
                // C2-16: the selected filter is announced as selected.
                selected: _filter == f,
                button: true,
                child: ChoiceChip(
                  label: Text(_filterLabel[f]!),
                  selected: _filter == f,
                  onSelected: (_) => setState(() => _filter = f),
                  selectedColor: C.accent,
                  backgroundColor: C.surface,
                  labelStyle: TextStyle(
                    fontSize: 12.5,
                    color: _filter == f ? C.onAccent : C.muted,
                    fontWeight: FontWeight.w600,
                  ),
                  showCheckmark: false,
                  shape: StadiumBorder(side: BorderSide(color: C.line)),
                ),
              ),
          ],
        ),
          ),
        ),
      ),
      const Divider(),
    ];

    // 1.6.4 retest: a failed refresh used to swap the whole list for an
    // error, so pulling to refresh offline emptied a chat list that was
    // still perfectly readable. With a list in hand, keep it and say why it
    // may be out of date; only a first load with nothing to show errors.
    Widget list(List<Widget> lead, Widget Function() body) => convs.when(
      skipError: true,
      loading: () => ListView(
        children: [
          ...lead,
          const Padding(
            padding: EdgeInsets.only(top: 60),
            child: Center(child: AppLoader(label: 'Loading chats…')),
          ),
        ],
      ),
      error: (e, _) => ListView(
        children: [
          ...lead,
          EmptyState('Could not load chats', hint: friendlyError(e)),
        ],
      ),
      data: (_) => body(),
    );

    final content = list(landscape ? header : const [], () {
      final all = convs.value!;
      final needle = _q.trim().toLowerCase();
      final rows = pinUrgent(
        all
            .where(
              (c) =>
                  matchesFilter(c, _filter, auth.userId ?? '') &&
                  (needle.isEmpty ||
                      '${contactName(c.contact)} ${c.lastMessageText ?? ''}'
                          .toLowerCase()
                          .contains(needle)),
            )
            .toList(),
      );
      final lead = <Widget>[
        if (landscape) ...header,
        if (convs.hasError)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
            child: Callout(
              'Could not refresh. ${friendlyError(convs.error!)}',
              icon: Icons.cloud_off_outlined,
            ),
          ),
      ];
      return RefreshIndicator(
        onRefresh: () async {
          // The failure is shown by the banner above; the indicator only
          // needs to know the attempt is over.
          try {
            final _ = await ref.refresh(conversationsProvider.future);
          } catch (_) {}
        },
        child: rows.isEmpty
            // QA-18: say what produced the empty list — the search,
            // the filter, or both.
            ? ListView(
                children: [
                  ...lead,
                  const SizedBox(height: 80),
                  needle.isNotEmpty
                      ? EmptyState(
                          'No chats match "${_q.trim()}"',
                          hint: _filter == InboxFilter.all
                              ? 'Check the spelling, or search by another name or word.'
                              : 'Only ${_filterLabel[_filter]} chats were searched. Try All.',
                        )
                      : EmptyState(
                          'No ${_filterLabel[_filter]!.toLowerCase()} chats',
                          hint: _filter == InboxFilter.all
                              ? 'New conversations show up here.'
                              : 'Try another filter.',
                        ),
                ],
              )
            : ListView.builder(
                itemCount: lead.length + rows.length,
                itemBuilder: (_, i) => i < lead.length
                    ? lead[i]
                    : _ConversationTile(
                        rows[i - lead.length],
                        hasDraft: drafts.contains(rows[i - lead.length].id),
                        department: depts[rows[i - lead.length].departmentId],
                      ),
              ),
      );
    });

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: landscape ? 44 : null,
        // QA-02: the second line is the WORKSPACE, not the signed-in person.
        // A workspace created before the onboarding wizard is named after
        // its owner's email ("admin@gmail.com"), so a bare name here read
        // as the previous user still being signed in. Say what it is.
        // N-06: in landscape (44 px bar, C2-05) it sits beside the title
        // rather than disappearing.
        title: Flex(
          direction: landscape ? Axis.horizontal : Axis.vertical,
          crossAxisAlignment: landscape
              ? CrossAxisAlignment.center
              : CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Inbox'),
            if (auth.workspace != null) ...[
              if (landscape) const SizedBox(width: 12),
              Flexible(
                child: Text(
                  'Workspace: ${auth.workspace!.name}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: C.muted,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ),
            ],
          ],
        ),
        actions: bellActions,
      ),
      body: landscape
          ? content
          : Column(
              children: [
                ...header,
                Expanded(child: content),
              ],
            ),
    );
  }
}

class _ConversationTile extends StatelessWidget {
  const _ConversationTile(this.c, {this.hasDraft = false, this.department});
  final Conversation c;
  final bool hasDraft;
  final String? department;

  @override
  Widget build(BuildContext context) {
    final name = contactName(c.contact);
    // C2-16: one spoken summary per row instead of an unlabelled image.
    final spoken = [
      name,
      if (c.unreadCount > 0) '${c.unreadCount} unread',
      if (c.priority != 'normal') '${priorityLabel(c.priority)} priority',
      if (hasDraft) 'draft',
      _channelLabel[c.channel]!,
      ?department,
      if (c.isClosed) 'closed',
      c.lastMessageText ?? 'No messages yet',
      relativeTime(c.lastMessageAt),
    ].join(', ');
    return Semantics(
      label: spoken,
      button: true,
      excludeSemantics: true,
      child: InkWell(
        onTap: () {
          // Coming back must not re-focus the search box (QA-22).
          FocusManager.instance.primaryFocus?.unfocus();
          context.push('/chat/${c.id}');
        },
        borderRadius: BorderRadius.circular(18),
        child: Container(
          constraints: const BoxConstraints(minHeight: kHit),
          margin: const EdgeInsets.fromLTRB(12, 5, 12, 5),
          padding: const EdgeInsets.all(12),
          decoration: cardDecoration(radius: 18),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 10,
            children: [
              AppAvatar(name, channel: c.channel),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                        Text(
                          relativeTime(c.lastMessageAt),
                          style: TextStyle(fontSize: 11.5, color: C.muted),
                        ),
                      ],
                    ),
                    Row(
                      spacing: 8,
                      children: [
                        Expanded(
                          child: Text(
                            c.lastMessageText ?? 'No messages yet',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: C.muted, fontSize: 12.5),
                          ),
                        ),
                        if (c.unreadCount > 0)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            decoration: BoxDecoration(
                              color: C.accent,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              '${c.unreadCount}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Wrap(
                      spacing: 4,
                      children: [
                        Pill(_channelLabel[c.channel]!),
                        // C2-20: every non-normal level is marked, Low included.
                        if (c.priority != 'normal')
                          Pill(
                            priorityLabel(c.priority),
                            tone: c.priority == 'urgent'
                                ? PillTone.bad
                                : isHighPriority(c.priority)
                                ? PillTone.warn
                                : PillTone.plain,
                          ),
                        if (hasDraft) const Pill('Draft', tone: PillTone.ok),
                        // C2-11: where the chat is routed.
                        if (department != null) Pill(department!),
                        if (!isReplyWindowOpen(c))
                          const Pill('Window closed', tone: PillTone.warn),
                        if (c.isClosed) const Pill('Closed'),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
