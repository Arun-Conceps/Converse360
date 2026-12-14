import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api.dart';
import '../../core/theme.dart';
import '../../state/auth.dart';
import '../../state/data_c2.dart';
import '../../state/data_ops.dart';
import '../../ui/c2.dart';
import '../../ui/widgets.dart';
import '../../ui/notification_bell.dart';

bool _canManage(String? role) => role == 'owner' || role == 'admin';

/// M02 team and roles. Everything that changes access goes through the API's
/// admin-guarded routes (which call the same RPCs as the web app); the phone
/// decides only what to offer, never what is allowed.
class TeamScreen extends ConsumerWidget {
  const TeamScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final myRole = ref.watch(authProvider).workspace?.role;
    final team = ref.watch(teamProvider);
    final plan = ref.watch(planInfoProvider).value;
    final invites = ref.watch(invitationsProvider).value ?? const [];
    final load = ref.watch(assignmentLoadProvider).value ?? const {};
    final depts = ref.watch(departmentsProvider).value ?? const <Department>[];
    final deptName = {for (final d in depts) d.id: d.name};

    Future<void> refresh() async {
      ref.invalidate(teamProvider);
      ref.invalidate(departmentsProvider);
      ref.invalidate(invitationsProvider);
      ref.invalidate(assignmentLoadProvider);
      ref.invalidate(planInfoProvider);
      await ref.read(teamProvider.future);
    }

    final count = team.value?.length;
    final limit = plan?.seatLimit;

    return Scaffold(
      appBar: AppBar(title: const Text('Team & access'), actions: bellActions),
      body: TabPage(
        onRefresh: refresh,
        children: [
          SoftCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(
                                  text: count == null ? '…' : '$count',
                                  style: const TextStyle(
                                    fontSize: 27,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                TextSpan(
                                  text: limit == null
                                      ? '  members'
                                      : '  of $limit seats',
                                  style: TextStyle(
                                    color: C.muted,
                                    fontSize: 13,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Text(
                            'Owners, admins, agents and viewers',
                            style: TextStyle(color: C.muted, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                    if (_canManage(myRole))
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: C.accent,
                          minimumSize: const Size(0, kHit),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(15),
                          ),
                        ),
                        onPressed: () => showInviteSheet(context, ref),
                        icon: const Icon(Icons.person_add_alt_1, size: 18),
                        label: const Text('Invite'),
                      ),
                  ],
                ),
                if (count != null && limit != null && limit > 0) ...[
                  const SizedBox(height: 14),
                  // N-12: the bar repeats the figure above it, and TalkBack read
                  // its percentage first ("30, 3 of 10 seats"). The text says it.
                  ExcludeSemantics(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(20),
                      child: LinearProgressIndicator(
                        value: (count / limit).clamp(0, 1).toDouble(),
                        minHeight: 8,
                        color: C.accent,
                        backgroundColor: const Color(0xFFEAF0E9),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          SectionLabel(
            'Team directory',
            trailing: Text(
              _canManage(myRole) ? 'Tap to edit access' : '',
              style: TextStyle(color: C.muted, fontSize: 12),
            ),
          ),
          AsyncSection(
            team,
            onRetry: () => ref.invalidate(teamProvider),
            data: (members) => members.isEmpty
                ? const EmptyState('No teammates yet')
                : MenuGroup([
                    for (final m in members)
                      MemberRow(
                        member: m,
                        load: load[m.userId],
                        department: deptName[m.departmentId],
                        onTap: () => showMemberSheet(context, ref, m),
                      ),
                  ]),
          ),
          SectionLabel(
            'Departments',
            trailing: Text(
              depts.isEmpty ? '' : '${depts.length}',
              style: TextStyle(color: C.muted, fontSize: 12),
            ),
          ),
          MenuGroup([
            for (final d in depts)
              MenuRow(
                icon: Icons.groups_outlined,
                title: d.name,
                subtitle:
                    '${d.members} member${d.members == 1 ? '' : 's'} · ${d.openConversations} open chat${d.openConversations == 1 ? '' : 's'}',
                onTap: _canManage(myRole)
                    ? () => _departmentActions(context, ref, d)
                    : null,
              ),
            if (_canManage(myRole))
              MenuRow(
                icon: Icons.add,
                title: 'Add department',
                subtitle: depts.isEmpty
                    ? 'Split the inbox by team, e.g. Sales and Support'
                    : null,
                onTap: () => _editDepartment(context, ref, null),
              )
            else if (depts.isEmpty)
              const MenuRow(
                icon: Icons.groups_outlined,
                title: 'No departments',
                subtitle: 'Everyone shares one inbox',
              ),
          ]),
          if (invites.isNotEmpty) ...[
            SectionLabel(
              'Pending invitations',
              trailing: Text(
                '${invites.length}',
                style: TextStyle(color: C.muted, fontSize: 12),
              ),
            ),
            MenuGroup([
              for (final i in invites)
                MenuRow(
                  icon: Icons.mail_outline,
                  title: i.label?.isNotEmpty == true ? i.label! : 'Invite link',
                  subtitle:
                      '${roleLabel(i.role)} · expires ${fmtDate(i.expiresAt)}',
                  trailing: _canManage(myRole)
                      ? IconButton(
                          tooltip: 'Revoke',
                          icon: Icon(Icons.close, color: C.bad),
                          onPressed: () => _revoke(context, ref, i),
                        )
                      : null,
                ),
            ]),
          ],
          const SectionLabel('Permission framework'),
          const Callout(
            'Owner and Admin manage people, billing and campaigns. Agents work '
            'the inbox. Viewers can read but not change anything. Every change '
            'is checked again by the server, and nobody can raise their own role.',
          ),
        ],
      ),
    );
  }

  Future<void> _editDepartment(
    BuildContext context,
    WidgetRef ref,
    Department? d,
  ) async {
    final ctl = TextEditingController(text: d?.name ?? '');
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(d == null ? 'New department' : 'Rename department'),
        content: TextField(
          controller: ctl,
          autofocus: true,
          maxLength: 60,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Name'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctl.text),
            child: Text(d == null ? 'Create' : 'Save'),
          ),
        ],
      ),
    );
    ctl.dispose();
    if (name == null || name.trim().isEmpty) return;
    try {
      await ref
          .read(apiProvider)
          .request(
            d == null ? 'POST' : 'PATCH',
            d == null ? '/account/departments' : '/account/departments/${d.id}',
            body: {'name': name.trim()},
          );
      ref.invalidate(departmentsProvider);
      if (context.mounted) {
        toast(context, d == null ? 'Department created' : 'Department renamed');
      }
    } on ApiException catch (e) {
      if (context.mounted) toast(context, e.message);
    }
  }

  Future<void> _departmentActions(
    BuildContext context,
    WidgetRef ref,
    Department d,
  ) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                d.name,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 16,
                ),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Rename'),
              onTap: () => Navigator.pop(c, 'rename'),
            ),
            ListTile(
              leading: Icon(Icons.delete_outline, color: C.bad),
              title: Text('Delete', style: TextStyle(color: C.bad)),
              subtitle: const Text(
                'Its chats go to the shared queue and its members to no department',
              ),
              onTap: () => Navigator.pop(c, 'delete'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (!context.mounted) return;
    if (action == 'rename') return _editDepartment(context, ref, d);
    if (action != 'delete') return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete ${d.name}?'),
        content: const Text(
          'Nothing is lost: its conversations move to the shared queue, '
          'which every department can see.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: C.bad),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ref
          .read(apiProvider)
          .request('DELETE', '/account/departments/${d.id}');
      ref.invalidate(departmentsProvider);
      ref.invalidate(teamProvider);
      if (context.mounted) toast(context, '${d.name} deleted');
    } on ApiException catch (e) {
      if (context.mounted) toast(context, e.message);
    }
  }

  Future<void> _revoke(
    BuildContext context,
    WidgetRef ref,
    Invitation i,
  ) async {
    try {
      await ref
          .read(apiProvider)
          .request('DELETE', '/account/invitations/${i.id}');
      ref.invalidate(invitationsProvider);
      if (context.mounted) toast(context, 'Invitation revoked');
    } on ApiException catch (e) {
      if (context.mounted) toast(context, e.message);
    }
  }
}

class MemberRow extends ConsumerWidget {
  const MemberRow({
    super.key,
    required this.member,
    this.load,
    this.onTap,
    this.department,
  });
  final Member member;
  final Load? load;
  final String? department;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shown = shownAvailabilityOf(
      member.availability,
      ref.watch(presenceProvider).value?[member.userId],
      suspended: member.suspended,
    );
    return MenuRow(
      icon: Icons.person,
      leading: Stack(
        clipBehavior: Clip.none,
        children: [
          AppAvatar(member.name, size: 42),
          Positioned(
            right: -1,
            bottom: -1,
            child: AvailabilityDot(shown, size: 13),
          ),
        ],
      ),
      title: member.name,
      subtitle:
          // C2-21: "handled" counted chats still open, so a chat assigned
          // a second ago showed as handled. Resolved = closed.
          '${memberRoleLabel(member.role, member.capabilities)}${department == null ? '' : ' · $department'} · ${member.suspended ? 'Suspended' : availabilityLabels[shown] ?? shown} · ${load?.open ?? 0} open · ${(load?.total ?? 0) - (load?.open ?? 0)} resolved',
      onTap: onTap,
      trailing: Pill(
        member.suspended
            ? 'Suspended'
            : memberRoleLabel(member.role, member.capabilities),
        tone: member.suspended
            ? PillTone.plain
            : member.role == 'owner' || member.role == 'admin'
            ? PillTone.ok
            : PillTone.plain,
      ),
    );
  }
}

// ---- invite -----------------------------------------------------------------

Future<void> showInviteSheet(BuildContext context, WidgetRef ref) =>
    showAppSheet<void>(context, builder: (_) => const _InviteSheet());

class _InviteSheet extends ConsumerStatefulWidget {
  const _InviteSheet();
  @override
  ConsumerState<_InviteSheet> createState() => _InviteSheetState();
}

class _InviteSheetState extends ConsumerState<_InviteSheet> {
  final _label = TextEditingController();
  String _role = 'agent';
  bool _busy = false;
  String? _url, _error;

  @override
  void dispose() {
    _label.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final res =
          await ref
                  .read(apiProvider)
                  .request(
                    'POST',
                    '/account/invitations',
                    body: {
                      'role': _role,
                      'label': _label.text.trim(),
                      'expiresInDays': 7,
                    },
                  )
              as Map<String, dynamic>;
      ref.invalidate(invitationsProvider);
      setState(() => _url = res['url'] as String?);
    } on ApiException catch (e) {
      setState(
        () => _error = e.code == 'limit_reached' || e.status == 402
            ? 'Your plan has no free seats. Upgrade on the web to invite more people.'
            : e.message,
      );
    } catch (e) {
      setState(
        () => _error = 'Could not create the invite. Check your connection.',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final myRole = ref.watch(authProvider).workspace?.role;
    if (myRole != 'owner' && myRole != 'admin') {
      return const Padding(
        padding: EdgeInsets.all(12),
        child: Text('Only an Owner or Admin can invite people.'),
      );
    }
    if (_url != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          const Text(
            'Invite link ready',
            style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
          ),
          Text(
            'Send this link to your teammate. It works once and expires in 7 days.',
            style: TextStyle(color: C.muted),
          ),
          SoftCard(
            padding: 12,
            child: SelectableText(
              _url!,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            ),
          ),
          AppButton(
            'Copy link',
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: _url!));
              if (context.mounted) toast(context, 'Link copied');
            },
          ),
          AppButton(
            'Share on WhatsApp',
            onPressed: () {
              final text = Uri.encodeComponent(
                'Join our Converse360 workspace: $_url',
              );
              launchUrl(
                Uri.parse('https://wa.me/?text=$text'),
                mode: LaunchMode.externalApplication,
              );
            },
          ),
        ],
      );
    }
    // The API refuses a role above the inviter's own; admin+ may mint admin.
    const roles = ['agent', 'viewer', 'admin'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        const Text(
          'Invite a teammate',
          style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
        ),
        TextField(
          controller: _label,
          maxLength: 80,
          decoration: const InputDecoration(
            labelText: 'Who is it for? (name or email, optional)',
          ),
        ),
        DropdownButtonFormField<String>(
          initialValue: _role,
          decoration: const InputDecoration(labelText: 'Role'),
          items: [
            for (final r in roles)
              DropdownMenuItem(value: r, child: Text(roleLabel(r))),
          ],
          onChanged: (v) => setState(() => _role = v ?? 'agent'),
        ),
        if (_error != null)
          Text(_error!, style: TextStyle(color: C.bad, fontSize: 12.5)),
        AppButton('Create invite link', loading: _busy, onPressed: _create),
      ],
    );
  }
}

// ---- member detail ------------------------------------------------------------

Future<void> showMemberSheet(BuildContext context, WidgetRef ref, Member m) =>
    showAppSheet<void>(context, builder: (_) => _MemberSheet(m));

class _MemberSheet extends ConsumerStatefulWidget {
  const _MemberSheet(this.member);
  final Member member;
  @override
  ConsumerState<_MemberSheet> createState() => _MemberSheetState();
}

class _MemberSheetState extends ConsumerState<_MemberSheet> {
  /// The member as last read. QA-26: the sheet used to show the snapshot it
  /// opened with, so every change had to close it — each toggle threw the
  /// admin out mid-task. It re-reads after a change and stays open.
  late Member _m = widget.member;

  Future<void> _reload() async {
    ref.invalidate(teamProvider);
    final team = await ref.read(teamProvider.future);
    for (final t in team) {
      if (t.userId == _m.userId && mounted) setState(() => _m = t);
    }
  }

  bool _busy = false;

  Future<void> _setRole(String role) async {
    setState(() => _busy = true);
    try {
      await ref
          .read(apiProvider)
          .request(
            'PATCH',
            '/account/members/${widget.member.userId}',
            body: {'role': role},
          );
      await _reload();
      if (mounted) toast(context, '${_m.name} is now ${roleLabel(role)}');
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove ${widget.member.name}?'),
        content: const Text(
          'They lose access to this workspace straight away. Their other '
          'workspaces are not affected. Reassign their open chats first.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: C.bad),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      await ref
          .read(apiProvider)
          .request('DELETE', '/account/members/${widget.member.userId}');
      ref.invalidate(teamProvider);
      if (mounted) {
        Navigator.of(context).pop();
        toast(context, '${widget.member.name} was removed');
      }
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Suspend: access to this workspace stops at once, nothing is deleted.
  /// Their open chats go to the teammate picked here, or are unassigned.
  Future<void> _suspend() async {
    final team = (ref.read(teamProvider).value ?? const <Member>[])
        .where(
          (t) =>
              t.userId != widget.member.userId &&
              !t.suspended &&
              t.role != 'viewer',
        )
        .toList();
    String? transferTo;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text('Suspend ${widget.member.name}?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'They lose access to this workspace straight away. Nothing is '
                'deleted, and you can reactivate them with the same role.',
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String?>(
                initialValue: transferTo,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Their open chats go to',
                ),
                items: [
                  const DropdownMenuItem(
                    value: null,
                    child: Text('Nobody (unassigned)'),
                  ),
                  for (final t in team)
                    DropdownMenuItem(value: t.userId, child: Text(t.name)),
                ],
                onChanged: (v) => setLocal(() => transferTo = v),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: C.bad),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Suspend'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      final r = await ref
          .read(apiProvider)
          .request(
            'POST',
            '/account/members/${widget.member.userId}/suspend',
            body: {'transfer_to': ?transferTo},
          );
      ref.invalidate(teamProvider);
      ref.invalidate(assignmentLoadProvider);
      final moved = r is Map ? r['conversations_moved'] : null;
      if (mounted) {
        Navigator.of(context).pop();
        toast(
          context,
          '${widget.member.name} is suspended${moved is int && moved > 0 ? ' · $moved chat(s) moved' : ''}',
        );
      }
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// PUT /account/members/:id/capabilities — the whole set, server-cleaned.
  Future<void> _setCapability(String cap, bool on) async {
    final m = _m;
    // Granting lets an agent start (or release) campaigns that cost money,
    // so it is confirmed; taking it away is not.
    if (on) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Let ${m.name} ${_capabilityVerb[cap]}?'),
          content: Text(
            cap == 'campaign_manager'
                ? 'They will be able to create and schedule campaigns to your contacts. '
                      'Your approval settings still apply.'
                : 'They will be able to approve campaigns, which sends them to customers.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Allow'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    final next = {...m.capabilities};
    on ? next.add(cap) : next.remove(cap);
    setState(() => _busy = true);
    try {
      await ref
          .read(apiProvider)
          .request(
            'PUT',
            '/account/members/${m.userId}/capabilities',
            body: {'capabilities': next.toList()},
          );
      await _reload();
      if (mounted) {
        toast(
          context,
          on
              ? '${m.name} can now ${_capabilityVerb[cap]}'
              : '${m.name} can no longer ${_capabilityVerb[cap]}',
        );
      }
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// PUT /account/members/:id/scope — only the keys sent change.
  Future<void> _setScope(Map<String, Object?> body, String done) async {
    setState(() => _busy = true);
    try {
      await ref
          .read(apiProvider)
          .request(
            'PUT',
            '/account/members/${widget.member.userId}/scope',
            body: body,
          );
      ref.invalidate(departmentsProvider);
      await _reload();
      if (mounted) toast(context, done);
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static const _capabilityVerb = {
    'campaign_manager': 'create campaigns',
    'campaign_approver': 'approve campaigns',
  };

  Future<void> _reactivate() async {
    setState(() => _busy = true);
    try {
      await ref
          .read(apiProvider)
          .request(
            'POST',
            '/account/members/${widget.member.userId}/reactivate',
          );
      await _reload();
      if (mounted) toast(context, '${_m.name} is active again');
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Migration 117. Owners and admins always see every chat, so for them
  /// only the department (a label and a count) is offered.
  List<Widget> _inboxAccess(Member m) {
    final depts = ref.watch(departmentsProvider).value ?? const <Department>[];
    final scoped = m.role == 'agent' || m.role == 'viewer';
    if (depts.isEmpty && !scoped) return const [];
    return [
      const SizedBox(height: 14),
      const Text('Inbox access', style: TextStyle(fontWeight: FontWeight.w700)),
      const SizedBox(height: 8),
      if (depts.isNotEmpty)
        DropdownButtonFormField<String?>(
          initialValue: depts.any((d) => d.id == m.departmentId)
              ? m.departmentId
              : null,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Department'),
          items: [
            const DropdownMenuItem(value: null, child: Text('No department')),
            for (final d in depts)
              DropdownMenuItem(value: d.id, child: Text(d.name)),
          ],
          onChanged: _busy
              ? null
              : (v) {
                  if (v == m.departmentId) return;
                  final name = depts
                      .where((d) => d.id == v)
                      .map((d) => d.name)
                      .firstOrNull;
                  _setScope(
                    {
                      'department_id': v,
                      // Leaving a department cannot leave a department-only
                      // inbox pointing at nothing.
                      if (v == null && m.inboxScope == 'department')
                        'inbox_scope': 'all',
                    },
                    name == null
                        ? '${m.name} has no department'
                        : '${m.name} is in $name',
                  );
                },
        ),
      if (scoped) ...[
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final s in inboxScopes)
              ChoiceChip(
                label: Text(inboxScopeLabel(s)),
                selected: m.inboxScope == s,
                selectedColor: C.accentSoft,
                // C2-16: the chosen chip stays ENABLED (a no-op tap) — a
                // disabled chip drops out of TalkBack, so the current choice
                // was the one thing a screen reader could not find.
                onSelected:
                    _busy || (s == 'department' && m.departmentId == null)
                    ? null
                    : (_) {
                        if (m.inboxScope == s) return;
                        _setScope(
                          {'inbox_scope': s},
                          '${m.name} now sees: ${inboxScopeLabel(s).toLowerCase()}',
                        );
                      },
              ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          m.departmentId == null && depts.isNotEmpty
              ? '${inboxScopeHint(m.inboxScope)}. Put them in a department to limit them to it.'
              : inboxScopeHint(m.inboxScope),
          style: TextStyle(color: C.muted, fontSize: 12),
        ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final m = _m;
    final a = ref.watch(authProvider);
    final load = ref.watch(assignmentLoadProvider).value?[m.userId];
    final isMe = m.userId == a.userId;
    final editable =
        _canManage(a.workspace?.role) && !isMe && m.role != 'owner';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          spacing: 12,
          children: [
            AppAvatar(m.name, size: 56),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    m.name,
                    style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Text(
                    m.email ?? roleLabel(m.role),
                    style: TextStyle(color: C.muted),
                  ),
                ],
              ),
            ),
          ],
        ),
        const Divider(height: 26),
        KeyValueRow('Role', memberRoleLabel(m.role, m.capabilities)),
        KeyValueRow(
          'Status',
          m.suspended
              ? 'Suspended since ${fmtDate(m.suspendedAt)}'
              : availabilityLabels[shownAvailabilityOf(
                      m.availability,
                      ref.watch(presenceProvider).value?[m.userId],
                      suspended: m.suspended,
                    )] ??
                    m.availability,
        ),
        KeyValueRow('Open conversations', '${load?.open ?? 0}'),
        KeyValueRow(
          'Resolved conversations',
          '${(load?.total ?? 0) - (load?.open ?? 0)}',
        ),
        KeyValueRow('Joined', fmtDate(m.joinedAt)),
        const SizedBox(height: 10),
        if (editable) ...[
          const Text(
            'Change role',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final r in const ['admin', 'agent', 'viewer'])
                ChoiceChip(
                  label: Text(roleLabel(r)),
                  selected: m.role == r,
                  selectedColor: C.accentSoft,
                  onSelected: _busy
                      ? null
                      : (_) {
                          if (m.role != r) _setRole(r);
                        },
                ),
            ],
          ),
          // Handoff permission matrix: an Agent gets campaign access only
          // when an Owner/Admin grants it. Owners/admins already have it and a
          // viewer may never send, so the toggles exist for agents only.
          if (m.role == 'agent') ...[
            const SizedBox(height: 14),
            const Text(
              'Campaign permissions',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Campaign Manager'),
              subtitle: const Text('Create and schedule campaigns'),
              value: m.capabilities.contains('campaign_manager'),
              onChanged: _busy
                  ? null
                  : (v) => _setCapability('campaign_manager', v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Campaign approver'),
              subtitle: const Text(
                'Approve or reject campaigns before they send',
              ),
              value: m.capabilities.contains('campaign_approver'),
              onChanged: _busy
                  ? null
                  : (v) => _setCapability('campaign_approver', v),
            ),
          ],
          ..._inboxAccess(m),
          const SizedBox(height: 14),
          if (m.suspended)
            AppButton('Reactivate', loading: _busy, onPressed: _reactivate)
          else if (m.role != 'admin' || a.workspace?.role == 'owner')
            AppButton(
              'Suspend access',
              danger: true,
              loading: _busy,
              onPressed: _suspend,
            ),
          const SizedBox(height: 8),
          AppButton(
            'Remove from workspace',
            danger: true,
            loading: _busy,
            onPressed: _remove,
          ),
          const SizedBox(height: 10),
          const Callout(
            'Role changes and removals are checked by the server and take effect '
            'on their next request.',
          ),
        ] else
          Callout(
            isMe
                ? 'This is you. Ask another admin or the owner to change your role.'
                : m.role == 'owner'
                ? 'The owner\'s access can only change by transferring ownership on the web.'
                : 'Only an Owner or Admin can change access.',
          ),
      ],
    );
  }
}
