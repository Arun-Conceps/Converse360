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
import '../../ui/polish.dart';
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
                                    fontWeight: FontWeight.w700,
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
                      GradientButton(
                        label: 'Invite',
                        icon: Icons.person_add_alt_1,
                        expand: false,
                        height: kHit,
                        radius: 15,
                        onPressed: () => showInviteSheet(context, ref),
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
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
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
          OutlinedButton(
            onPressed: () => Navigator.pop(ctx),
            style: OutlinedButton.styleFrom(
                foregroundColor: C.fg, side: BorderSide(color: C.line)),
            child: const Text('Cancel'),
          ),
          GradientButton(
            label: d == null ? 'Create' : 'Save',
            expand: false,
            height: kHit,
            onPressed: () => Navigator.pop(ctx, ctl.text),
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
                  fontWeight: FontWeight.w600,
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
    final ok = await showConfirm(
      context,
      icon: Icons.delete_outline,
      danger: true,
      title: 'Delete ${d.name}?',
      body:
          'Nothing is lost: its conversations move to the shared queue, '
          'which every department can see.',
      action: 'Delete',
    );
    if (!ok) return;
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
    // Keyboard inset: applied once by showAppSheet for every sheet.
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
          const _SheetHeader(
            icon: Icons.mark_email_read_outlined,
            title: 'Invite link ready',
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
            primary: true,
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
    return Padding(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _SheetHeader(
            icon: Icons.person_add_alt_1_outlined,
            title: 'Invite a teammate',
            subtitle: 'They get a one-time link that expires in 7 days.',
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _label,
            maxLength: 80,
            textInputAction: TextInputAction.done,
            decoration: const InputDecoration(
              labelText: 'Who is it for? (optional)',
              hintText: 'Name or email',
              prefixIcon: Icon(Icons.badge_outlined),
            ),
          ),
          const _SheetLabel('Role', icon: Icons.shield_outlined),
          _Panel(
            children: [
              for (final r in roles)
                _OptionTile(
                  icon: _roleIcon(r),
                  title: roleLabel(r),
                  hint: _roleBlurb(r),
                  selected: _role == r,
                  onTap: () => setState(() => _role = r),
                ),
            ],
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: TextStyle(color: C.bad, fontSize: 12.5)),
          ],
          const SizedBox(height: 16),
          AppButton(
            'Create invite link',
            primary: true,
            loading: _busy,
            onPressed: _create,
          ),
        ],
      ),
    );
  }
}

/// Icon tile + title (+ subtitle) at the top of a team sheet.
class _SheetHeader extends StatelessWidget {
  const _SheetHeader({required this.icon, required this.title, this.subtitle});
  final IconData icon;
  final String title;
  final String? subtitle;
  @override
  Widget build(BuildContext context) => Row(
    spacing: 14,
    children: [
      Container(
        width: 48,
        height: 48,
        decoration: BoxDecoration(
          color: C.accentSoft,
          borderRadius: BorderRadius.circular(15),
        ),
        child: Icon(icon, color: C.accent, size: 24),
      ),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 2,
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w600,
                color: C.fg,
              ),
            ),
            if (subtitle != null)
              Text(subtitle!, style: TextStyle(color: C.muted, fontSize: 13)),
          ],
        ),
      ),
    ],
  );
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
    final ok = await showConfirm(
      context,
      icon: Icons.person_remove_outlined,
      danger: true,
      title: 'Remove ${widget.member.name}?',
      body:
          'They lose access to this workspace straight away. Their other '
          'workspaces are not affected. Reassign their open chats first.',
      action: 'Remove',
    );
    if (!ok) return;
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
    final ok = await showConfirm(
      context,
      icon: Icons.pause_circle_outline,
      danger: true,
      title: 'Suspend ${widget.member.name}?',
      body:
          'They lose access to this workspace straight away. Nothing is '
          'deleted, and you can reactivate them with the same role.',
      action: 'Suspend',
      extra: (setLocal) => DropdownButtonFormField<String?>(
        initialValue: transferTo,
        isExpanded: true,
        decoration: const InputDecoration(
          labelText: 'Their open chats go to',
          prefixIcon: Icon(Icons.forward_to_inbox_outlined),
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
    );
    if (!ok) return;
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
      final ok = await showConfirm(
        context,
        icon: cap == 'campaign_manager'
            ? Icons.campaign_outlined
            : Icons.verified_outlined,
        title: 'Let ${m.name} ${_capabilityVerb[cap]}?',
        body: cap == 'campaign_manager'
            ? 'They will be able to create and schedule campaigns to your contacts. '
                  'Your approval settings still apply.'
            : 'They will be able to approve campaigns, which sends them to customers.',
        action: 'Allow',
      );
      if (!ok || !mounted) return;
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

  /// Department picker: a sheet of icon rows with a check on the current
  /// one, instead of a bare dropdown popup. Returns ('', none) or the id;
  /// null when dismissed.
  Future<void> _pickDepartment(Member m, List<Department> depts) async {
    const none = '';
    final picked = await showAppSheet<String>(
      context,
      builder: (ctx) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          const _SheetHeader(
            icon: Icons.apartment_outlined,
            title: 'Department',
            subtitle: 'Groups chats and teammates; used by inbox scope.',
          ),
          const SizedBox(height: 10),
          _OptionTile(
            icon: Icons.do_not_disturb_on_outlined,
            title: 'No department',
            hint: 'Sees the shared queue only',
            selected: m.departmentId == null,
            onTap: () => Navigator.pop(ctx, none),
          ),
          for (final d in depts)
            _OptionTile(
              icon: Icons.groups_2_outlined,
              title: d.name,
              selected: m.departmentId == d.id,
              onTap: () => Navigator.pop(ctx, d.id),
            ),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    final v = picked == none ? null : picked;
    if (v == m.departmentId) return;
    final name = depts.where((d) => d.id == v).map((d) => d.name).firstOrNull;
    await _setScope(
      {
        'department_id': v,
        // Leaving a department cannot leave a department-only
        // inbox pointing at nothing.
        if (v == null && m.inboxScope == 'department') 'inbox_scope': 'all',
      },
      name == null ? '${m.name} has no department' : '${m.name} is in $name',
    );
  }

  /// Migration 117. Owners and admins always see every chat, so for them
  /// only the department (a label and a count) is offered.
  List<Widget> _inboxAccess(Member m) {
    final depts = ref.watch(departmentsProvider).value ?? const <Department>[];
    final scoped = m.role == 'agent' || m.role == 'viewer';
    if (depts.isEmpty && !scoped) return const [];
    final deptName = depts
        .where((d) => d.id == m.departmentId)
        .map((d) => d.name)
        .firstOrNull;
    return [
      const _SheetLabel('Inbox access', icon: Icons.inbox_outlined),
      _Panel(
        children: [
          if (depts.isNotEmpty)
            _OptionTile(
              icon: Icons.apartment_outlined,
              title: deptName ?? 'No department',
              hint: 'Department · tap to change',
              selected: false,
              onTap: _busy ? null : () => _pickDepartment(m, depts),
              trailing: Icon(Icons.chevron_right_rounded, color: C.muted),
            ),
          if (scoped)
            for (final s in inboxScopes)
              _OptionTile(
                icon: _scopeIcon(s),
                title: inboxScopeLabel(s),
                hint: inboxScopeHint(s),
                selected: m.inboxScope == s,
                // C2-16: the chosen option stays ENABLED (a no-op tap) — a
                // disabled one drops out of TalkBack, so the current choice
                // was the one thing a screen reader could not find.
                onTap: _busy || (s == 'department' && m.departmentId == null)
                    ? null
                    : () {
                        if (m.inboxScope == s) return;
                        _setScope(
                          {'inbox_scope': s},
                          '${m.name} now sees: ${inboxScopeLabel(s).toLowerCase()}',
                        );
                      },
              ),
        ],
      ),
      if (scoped && m.departmentId == null && depts.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
          child: Text(
            'Put them in a department to limit them to it.',
            style: TextStyle(color: C.muted, fontSize: 12),
          ),
        ),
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
    final shown = shownAvailabilityOf(
      m.availability,
      ref.watch(presenceProvider).value?[m.userId],
      suspended: m.suspended,
    );
    final open = load?.open ?? 0;
    final resolved = (load?.total ?? 0) - open;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Header: avatar with its presence dot, name, email, role pill.
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: C.accentSoft,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            spacing: 14,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  AppAvatar(m.name, size: 58),
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: AvailabilityDot(shown, size: 15),
                  ),
                ],
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 3,
                  children: [
                    Text(
                      m.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        color: C.fg,
                      ),
                    ),
                    if (m.email != null && m.email != m.name)
                      Text(
                        m.email!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: C.muted, fontSize: 13),
                      ),
                    const SizedBox(height: 2),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: C.surface,
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 5,
                        children: [
                          Icon(_roleIcon(m.role), size: 14, color: C.accent),
                          Flexible(
                            child: Text(
                              memberRoleLabel(m.role, m.capabilities),
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: C.accent,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Row(
          spacing: 8,
          children: [
            _StatTile(
              icon: Icons.mark_chat_unread_outlined,
              value: '$open',
              label: 'Open chats',
            ),
            // C2-21: resolved = closed, never "handled".
            _StatTile(
              icon: Icons.task_alt_rounded,
              value: '$resolved',
              label: 'Resolved',
            ),
          ],
        ),
        const SizedBox(height: 10),
        _Panel(
          children: [
            _FactRow(
              icon: Icons.circle_outlined,
              label: 'Status',
              lead: AvailabilityDot(shown, size: 10),
              value: m.suspended
                  ? 'Suspended since ${fmtDate(m.suspendedAt)}'
                  : availabilityLabels[shown] ?? m.availability,
            ),
            _FactRow(
              icon: Icons.event_outlined,
              label: 'Joined',
              value: fmtDate(m.joinedAt),
            ),
          ],
        ),
        if (editable) ...[
          const _SheetLabel('Role', icon: Icons.shield_outlined),
          _RolePicker(
            value: m.role,
            onPick: _busy
                ? null
                : (r) {
                    if (m.role != r) _setRole(r);
                  },
          ),
          // Handoff permission matrix: an Agent gets campaign access only
          // when an Owner/Admin grants it. Owners/admins already have it and a
          // viewer may never send, so the toggles exist for agents only.
          if (m.role == 'agent') ...[
            const _SheetLabel(
              'Campaign permissions',
              icon: Icons.campaign_outlined,
            ),
            _Panel(
              children: [
                _SwitchTile(
                  icon: Icons.campaign_outlined,
                  title: 'Campaign Manager',
                  hint: 'Create and schedule campaigns',
                  value: m.capabilities.contains('campaign_manager'),
                  onChanged: _busy
                      ? null
                      : (v) => _setCapability('campaign_manager', v),
                ),
                _SwitchTile(
                  icon: Icons.verified_outlined,
                  title: 'Campaign approver',
                  hint: 'Approve or reject campaigns before they send',
                  value: m.capabilities.contains('campaign_approver'),
                  onChanged: _busy
                      ? null
                      : (v) => _setCapability('campaign_approver', v),
                ),
              ],
            ),
          ],
          ..._inboxAccess(m),
          const _SheetLabel('Access', icon: Icons.lock_outline),
          if (m.suspended)
            _ActionButton(
              icon: Icons.play_circle_outline,
              label: 'Reactivate',
              busy: _busy,
              onPressed: _reactivate,
            )
          else if (m.role != 'admin' || a.workspace?.role == 'owner')
            _ActionButton(
              icon: Icons.pause_circle_outline,
              label: 'Suspend access',
              danger: true,
              busy: _busy,
              onPressed: _suspend,
            ),
          const SizedBox(height: 8),
          _ActionButton(
            icon: Icons.person_remove_outlined,
            label: 'Remove from workspace',
            danger: true,
            busy: _busy,
            onPressed: _remove,
          ),
          const SizedBox(height: 12),
          const Callout(
            'Role changes and removals are checked by the server and take effect '
            'on their next request.',
          ),
        ] else ...[
          const SizedBox(height: 12),
          Callout(
            isMe
                ? 'This is you. Ask another admin or the owner to change your role.'
                : m.role == 'owner'
                ? 'The owner\'s access can only change by transferring ownership on the web.'
                : 'Only an Owner or Admin can change access.',
          ),
        ],
      ],
    );
  }
}

/// Full-width outlined action with a leading icon; red when [danger].
class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.danger = false,
    this.busy = false,
  });
  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final bool danger, busy;
  @override
  Widget build(BuildContext context) {
    final tone = danger ? C.bad : C.accent;
    return OutlinedButton.icon(
      onPressed: busy ? null : onPressed,
      icon: busy
          ? AppLoader(color: tone, size: 6)
          : Icon(icon, size: 20),
      label: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(kHit + 4),
        foregroundColor: tone,
        backgroundColor: danger ? C.badSoft : C.accentSoft,
        side: BorderSide(color: tone.withValues(alpha: 0.35)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    );
  }
}

// ---- shared pieces for the team sheets ----------------------------------------

IconData _roleIcon(String role) => switch (role) {
  'owner' => Icons.workspace_premium_outlined,
  'admin' => Icons.admin_panel_settings_outlined,
  'viewer' => Icons.visibility_outlined,
  _ => Icons.support_agent,
};

String _roleBlurb(String role) => switch (role) {
  'admin' => 'Manages the team, settings and every chat',
  'viewer' => 'Reads chats and reports, sends nothing',
  _ => 'Answers chats from the shared inbox',
};

IconData _scopeIcon(String s) => switch (s) {
  'department' => Icons.groups_outlined,
  'assigned' => Icons.assignment_ind_outlined,
  _ => Icons.all_inbox_outlined,
};


/// Small caps label above a section of a sheet.
class _SheetLabel extends StatelessWidget {
  const _SheetLabel(this.text, {this.icon});
  final String text;
  final IconData? icon;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(2, 18, 2, 8),
    child: Row(
      spacing: 6,
      children: [
        if (icon != null) Icon(icon, size: 15, color: C.muted),
        Text(
          text.toUpperCase(),
          style: TextStyle(
            color: C.muted,
            fontSize: 11.5,
            letterSpacing: 0.8,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ),
  );
}

/// A tinted panel grouping one section of a sheet.
class _Panel extends StatelessWidget {
  const _Panel({required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(6),
    decoration: BoxDecoration(
      color: C.bg,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: C.line),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 4,
      children: children,
    ),
  );
}

/// One selectable option: icon tile, title, optional hint, and a check when
/// chosen. The chosen tile stays ENABLED (a no-op tap) so TalkBack can still
/// find the current choice (C2-16); [onTap] null means unavailable.
class _OptionTile extends StatelessWidget {
  const _OptionTile({
    required this.icon,
    required this.title,
    this.hint,
    required this.selected,
    required this.onTap,
    this.trailing,
  });
  final IconData icon;
  final String title;
  final String? hint;
  final bool selected;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Semantics(
      selected: selected,
      button: true,
      enabled: enabled,
      child: Material(
        color: selected ? C.accentSoft : C.surface,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: kHit + 8),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: selected ? C.accent : Colors.transparent,
                width: 1.2,
              ),
            ),
            child: Opacity(
              opacity: enabled || selected ? 1 : 0.45,
              child: Row(
                spacing: 12,
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: selected ? C.accent : C.accentSoft,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Icon(
                      icon,
                      size: 19,
                      color: selected ? C.onAccent : C.accent,
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 1,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                            color: C.fg,
                          ),
                        ),
                        if (hint != null)
                          Text(
                            hint!,
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.35,
                              color: C.muted,
                            ),
                          ),
                      ],
                    ),
                  ),
                  trailing ??
                      (selected
                          ? Icon(
                              Icons.check_circle_rounded,
                              color: C.accent,
                              size: 21,
                            )
                          : const SizedBox(width: 21)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Three side-by-side role cards (icon over label) for the member sheet.
class _RolePicker extends StatelessWidget {
  const _RolePicker({required this.value, required this.onPick});
  final String value;
  final ValueChanged<String>? onPick;
  @override
  Widget build(BuildContext context) => Row(
    spacing: 8,
    children: [
      for (final r in const ['admin', 'agent', 'viewer'])
        Expanded(
          child: Semantics(
            selected: value == r,
            button: true,
            child: Material(
              color: value == r ? C.accentSoft : C.surface,
              borderRadius: BorderRadius.circular(14),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: onPick == null ? null : () => onPick!(r),
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: value == r ? C.accent : C.line,
                      width: value == r ? 1.2 : 1,
                    ),
                  ),
                  child: Column(
                    spacing: 6,
                    children: [
                      Icon(
                        _roleIcon(r),
                        size: 22,
                        color: value == r ? C.accent : C.muted,
                      ),
                      Text(
                        roleLabel(r),
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: value == r ? C.accent : C.fg,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
    ],
  );
}

/// Toggle row with an icon tile, for the campaign permissions.
class _SwitchTile extends StatelessWidget {
  const _SwitchTile({
    required this.icon,
    required this.title,
    required this.hint,
    required this.value,
    required this.onChanged,
  });
  final IconData icon;
  final String title, hint;
  final bool value;
  final ValueChanged<bool>? onChanged;
  @override
  Widget build(BuildContext context) => _OptionTile(
    icon: icon,
    title: title,
    hint: hint,
    selected: false,
    onTap: onChanged == null ? null : () => onChanged!(!value),
    trailing: Switch(value: value, onChanged: onChanged),
  );
}

/// A figure in a small tinted tile (member sheet: open / resolved chats).
class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.icon,
    required this.value,
    required this.label,
  });
  final IconData icon;
  final String value, label;
  @override
  Widget build(BuildContext context) => Expanded(
    child: Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: C.bg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: C.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          Icon(icon, size: 18, color: C.accent),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w600,
              color: C.fg,
            ),
          ),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: C.muted),
          ),
        ],
      ),
    ),
  );
}

/// Label/value row with a leading icon (member sheet facts).
class _FactRow extends StatelessWidget {
  const _FactRow({
    required this.icon,
    required this.label,
    required this.value,
    this.lead,
  });
  final IconData icon;
  final String label, value;
  final Widget? lead;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
    child: Row(
      spacing: 12,
      children: [
        Icon(icon, size: 19, color: C.muted),
        Expanded(
          child: Text(label, style: TextStyle(color: C.muted, fontSize: 13.5)),
        ),
        ?lead,
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: 13.5,
              color: C.fg,
            ),
          ),
        ),
      ],
    ),
  );
}
