import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/config.dart';
import '../core/theme.dart';
import '../state/access.dart';
import '../state/auth.dart';
import '../state/data_c2.dart';
import '../state/data_ops.dart';
import '../state/app_lock.dart';
import '../state/appearance.dart';
import '../ui/c2.dart' show AvailabilityDot, ownRoleLabel, toast;
import '../ui/widgets.dart';
import '../state/profile.dart';
import 'profile_screen.dart';
import 'profile_sheet.dart';
import '../ui/notification_bell.dart';
import '../core/errors.dart';
import '../ui/polish.dart';

/// More, as a MENU: tapping the More tab opens this as a sheet (profile,
/// fingerprint, search, then every module as a list row) instead of a page;
/// /more still renders the same list as a page for deep links. Tabs are
/// listed first, the current one ticked, so the menu is the one place every
/// destination can be reached from.

/// A nav tab offered at the top of the menu (given by the shell).
class MenuTab {
  const MenuTab({
    required this.icon,
    required this.title,
    required this.hint,
    required this.selected,
    required this.onTap,
  });
  final IconData icon;
  final String title;
  final String hint;
  final bool selected;
  final VoidCallback onTap;
}

/// Opens the menu as a tall sheet over [host] (the shell). Choosing a
/// destination closes the sheet first, then navigates from [host].
Future<void> showMoreMenu(BuildContext host, {List<MenuTab> tabs = const []}) =>
    showModalBottomSheet<void>(
      context: host,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: C.surface,
      constraints: const BoxConstraints(maxWidth: kMaxContentWidth),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.93,
        minChildSize: 0.5,
        maxChildSize: 0.95,
        builder: (ctx, controller) => Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: C.line,
                borderRadius: BorderRadius.circular(99),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 8, 4),
              child: Row(children: [
                Expanded(
                  child: Text('Menu',
                      style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: C.fg)),
                ),
                IconButton(
                  tooltip: 'Close',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => Navigator.pop(ctx),
                ),
              ]),
            ),
            const Divider(height: 1),
            Expanded(
              child: MenuPanel(
                host: host,
                inSheet: true,
                tabs: tabs,
                controller: controller,
              ),
            ),
          ],
        ),
      ),
    );

/// /more as a page (deep links); the More TAB opens [showMoreMenu] instead.
class MoreScreen extends StatelessWidget {
  const MoreScreen({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('More'), actions: bellActions),
        body: MaxWidth(child: MenuPanel(host: context, inSheet: false)),
      );
}

class _Entry {
  const _Entry({
    required this.icon,
    required this.title,
    required this.hint,
    required this.run,
    this.navigates = true,
    this.selected = false,
    this.leading,
    this.value,
  });
  final IconData icon;
  final String title;
  final String hint;

  /// Runs with the HOST context: after the sheet closed when [navigates].
  final void Function(BuildContext host) run;

  /// Navigation closes the sheet first; in-place actions (a picker, a
  /// toggle) open over the menu and leave it open.
  final bool navigates;
  final bool selected;
  final Widget? leading;
  final String? value;
}

/// The menu itself: profile, fingerprint, search, then grouped rows.
class MenuPanel extends ConsumerStatefulWidget {
  const MenuPanel({
    super.key,
    required this.host,
    required this.inSheet,
    this.tabs = const [],
    this.controller,
  });
  final BuildContext host;
  final bool inSheet;
  final List<MenuTab> tabs;
  final ScrollController? controller;
  @override
  ConsumerState<MenuPanel> createState() => _MenuPanelState();
}

class _MenuPanelState extends ConsumerState<MenuPanel> {
  String _q = '';

  void _run(_Entry e) {
    if (widget.inSheet && e.navigates) {
      Navigator.pop(context);
      e.run(widget.host);
    } else {
      e.run(widget.inSheet ? context : widget.host);
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = ref.watch(authProvider);
    final w = a.workspace;
    // What each role sees follows the handoff's permission matrix: Business
    // for owners/admins, Campaigns for whoever may create or approve them,
    // Messaging for whoever answers chats (everyone but a viewer).
    final access = currentAccess(ref);
    final view = ref.watch(roleViewProvider);
    final showCampaigns = access.createCampaigns || access.approveCampaigns;
    final showMessaging = access.reply && view != RoleView.campaign;
    final mode = ref.watch(appearanceProvider);
    final status = ref.watch(myAvailabilityProvider).value ?? 'online';

    _Entry go(IconData i, String t, String h, String path, {bool push = true}) =>
        _Entry(
          icon: i,
          title: t,
          hint: h,
          run: (c) => push ? c.push(path) : c.go(path),
        );

    final sections = <(String, List<_Entry>)>[
      if (widget.tabs.isNotEmpty)
        ('Menu', [
          for (final t in widget.tabs)
            _Entry(
              icon: t.icon,
              title: t.title,
              hint: t.hint,
              selected: t.selected,
              run: (_) => t.onTap(),
            ),
        ]),
      if (access.manageTeam)
        ('Business', [
          go(Icons.groups_outlined, 'Team & access',
              'Invite people, change roles', '/team'),
          go(Icons.bar_chart_rounded, 'Analytics',
              'Conversations, channels, agents', '/analytics'),
          go(Icons.credit_card_outlined, 'Plan & AI credits',
              'Subscription, seats and credit balance', '/plan'),
          go(Icons.monitor_heart_outlined, 'Account health',
              'WhatsApp number, templates, AI, billing', '/health'),
        ]),
      ('Sales & CRM', [
        if (view == RoleView.management)
          go(Icons.people_outline, 'Contacts', 'Everyone you talk to',
              '/contacts',
              push: false),
        go(Icons.view_kanban_outlined, 'Deals', 'Pipeline board', '/deals'),
        go(Icons.groups_2_outlined, 'Segments', 'Named audiences',
            '/tools?tab=0'),
      ]),
      if (showCampaigns)
        ('Campaigns', [
          go(Icons.insights_outlined, 'Campaign reports',
              'Delivered, read and replied', '/reports'),
          go(Icons.groups_2_outlined, 'Audience',
              'Reachable contacts, opt-outs, segments', '/audience'),
          go(Icons.fact_check_outlined, 'Approvals & queue',
              'Approve campaigns, see what is scheduled', '/approvals'),
        ]),
      if (showMessaging)
        ('Messaging', [
          _Entry(
            icon: Icons.circle_outlined,
            leading: AvailabilityDot(status, size: 16),
            title: 'Your status',
            hint: 'Shown to your team in this workspace',
            value: availabilityLabels[status] ?? status,
            navigates: false,
            run: (c) => _pickAvailability(c, ref, status),
          ),
          if (!access.manageTeam)
            // QA-34: opens under the name it was tapped by.
            go(Icons.speed, 'Service quality', 'Response times and CSAT',
                '/analytics?view=quality'),
          go(Icons.task_alt, 'My tasks', 'Chats waiting on your reply',
              '/tasks'),
          go(Icons.notifications_none, 'Notifications',
              'Assignments and @mentions', '/notifications'),
          go(Icons.bolt_outlined, 'Quick replies',
              'Saved replies for the / shortcut', '/quick-replies'),
        ]),
      ('Automation & AI', [
        go(Icons.account_tree_outlined, 'Automations & flows',
            'What is running, and how often', '/tools?tab=1'),
        go(Icons.smart_toy_outlined, 'AI agents', 'Status, mode and channels',
            '/tools?tab=3'),
        go(Icons.auto_awesome_outlined, 'Converse AI models',
            'Converse 01 Listen to 06 Flow', '/ai/models'),
      ]),
      ('Help & account', [
        _Entry(
          icon: switch (mode) {
            ThemeMode.light => Icons.light_mode_outlined,
            ThemeMode.dark => Icons.dark_mode_outlined,
            ThemeMode.system => Icons.settings_suggest_outlined,
          },
          title: 'Appearance',
          hint: 'Light, dark or follow the phone',
          value: switch (mode) {
            ThemeMode.light => 'Light',
            ThemeMode.dark => 'Dark',
            ThemeMode.system => 'System',
          },
          navigates: false,
          run: (c) =>
              showAppSheet<void>(c, builder: (_) => const AppearanceCard()),
        ),
        go(Icons.support_agent, 'Expert support',
            'Ask the Converse360 team for help', '/support'),
        // The workspace's plan is the owner's to pay for; the API routes
        // behind this screen are owner-only too.
        if (w?.role == 'owner')
          go(Icons.autorenew, 'Plan & billing', 'Autopay or manual pay',
              '/billing'),
        go(Icons.qr_code_scanner, 'Scan QR for web',
            'Log the web dashboard in as this account', '/scan-qr'),
        _Entry(
          icon: Icons.open_in_new,
          title: 'Web dashboard',
          hint: 'Full settings, billing and reports',
          run: (_) => launchUrl(
            Uri.parse(Config.webUrl),
            mode: LaunchMode.externalApplication,
          ),
        ),
        _Entry(
          icon: Icons.lock_outline,
          title: 'Change password',
          hint: 'Signs out your other devices',
          run: (c) => showChangePassword(c),
        ),
      ]),
    ];

    final q = _q.trim().toLowerCase();
    bool hit(_Entry e) =>
        q.isEmpty ||
        e.title.toLowerCase().contains(q) ||
        e.hint.toLowerCase().contains(q);
    final shown = [
      for (final (t, es) in sections)
        if (es.where(hit).isNotEmpty) (t, es.where(hit).toList()),
    ];

    return ListView(
      controller: widget.controller,
      padding: EdgeInsets.fromLTRB(
        16,
        14,
        16,
        24 +
            (widget.inSheet
                ? MediaQuery.paddingOf(context).bottom
                : MediaQuery.paddingOf(context).bottom),
      ),
      children: [
        _Header(
          name: w?.name ?? '',
          email: a.email,
          role: w?.role ?? '',
          canSwitch: a.workspaces.length > 1,
          onTap: () => _run(_Entry(
              icon: Icons.swap_horiz,
              title: '',
              hint: '',
              run: (c) => c.push('/select-workspace'))),
          onEdit: () => _run(_Entry(
              icon: Icons.edit,
              title: '',
              hint: '',
              run: (c) => c.push('/profile'))),
        ),
        const SizedBox(height: 12),
        const _FingerprintCard(),
        const SizedBox(height: 12),
        TextField(
          onChanged: (v) => setState(() => _q = v),
          autofillHints: null,
          enableSuggestions: false,
          autocorrect: false,
          decoration: InputDecoration(
            hintText: 'Search menu…',
            prefixIcon: const Icon(Icons.search_rounded),
            filled: true,
            fillColor: C.surface,
            contentPadding: const EdgeInsets.symmetric(vertical: 14),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: BorderSide(color: C.line),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: BorderSide(color: C.line),
            ),
          ),
        ),
        if (shown.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 32),
            child: Center(
              child: Text('Nothing matches "$_q"',
                  style: TextStyle(color: C.muted)),
            ),
          ),
        for (final (title, entries) in shown) ...[
          SectionLabel(title),
          Container(
            decoration: cardDecoration(radius: 22),
            clipBehavior: Clip.antiAlias,
            child: Column(children: [
              for (var i = 0; i < entries.length; i++) ...[
                if (i > 0) const Divider(height: 1, indent: 64),
                _Row(entry: entries[i], onTap: () => _run(entries[i])),
              ],
            ]),
          ),
        ],
        if (q.isEmpty) ...[
          const SizedBox(height: 18),
          _SignOutButton(
            email: a.email,
            onTap: () => _confirmSignOut(context, ref),
          ),
          const SizedBox(height: 16),
          Center(
            child: Text(
              'Converse360 · version ${Config.appVersion}',
              style: TextStyle(color: C.muted, fontSize: 12),
            ),
          ),
        ],
      ],
    );
  }
}

/// One menu row: icon, title, hint; a tick on the current tab, a value
/// (Light, Online) for a setting, a chevron for a destination.
class _Row extends StatelessWidget {
  const _Row({required this.entry, required this.onTap});
  final _Entry entry;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final e = entry;
    return Semantics(
      button: true,
      selected: e.selected,
      child: Material(
        color: e.selected ? C.accentSoft : Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 64),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 14, 12),
              child: Row(spacing: 16, children: [
                SizedBox(
                  width: 30,
                  child: Center(
                    child: e.leading ?? Icon(e.icon, color: C.accent, size: 26),
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: [
                      Text(e.title,
                          style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: C.fg)),
                      Text(e.hint,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: C.muted, fontSize: 13.5)),
                    ],
                  ),
                ),
                if (e.selected)
                  Container(
                    width: 26,
                    height: 26,
                    decoration:
                        BoxDecoration(color: C.accent, shape: BoxShape.circle),
                    child: Icon(Icons.check_rounded,
                        size: 18, color: C.onAccent),
                  )
                else if (e.value != null)
                  Text(e.value!,
                      style: TextStyle(
                          color: C.accent,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600))
                else
                  Icon(Icons.chevron_right_rounded, color: C.muted),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// "Unlock with fingerprint": its own card with a switch, same checks and
/// messages as the switch on My profile.
class _FingerprintCard extends ConsumerWidget {
  const _FingerprintCard();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = ref.watch(appLockProvider).enabled;
    Future<void> set(bool v) async {
      final r = await ref.read(appLockProvider.notifier).setEnabled(v);
      final msg = lockResultMessage(r, turningOn: v);
      if (msg != null && context.mounted) toast(context, msg);
    }

    return Container(
      decoration: cardDecoration(radius: 22),
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
      child: Row(spacing: 14, children: [
        Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: C.accentSoft,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Icon(Icons.fingerprint, color: C.accent, size: 28),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [
              Text('Unlock with fingerprint',
                  style: TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w600, color: C.fg)),
              Text('Sign in with one touch on this phone',
                  style: TextStyle(color: C.muted, fontSize: 13)),
            ],
          ),
        ),
        Switch(value: on, onChanged: set),
      ]),
    );
  }
}

Future<void> _confirmSignOut(BuildContext context, WidgetRef ref) async {
  final ok = await showConfirm(
    context,
    icon: Icons.logout_rounded,
    title: 'Sign out?',
    body: 'You will need your email and password to sign in again.',
    action: 'Sign out',
    danger: true,
  );
  if (!ok || !context.mounted) return;
  // QA-35: signing out takes a moment (drafts cleared, status set to
  // Offline, session ended) and nothing on screen said so, which read as
  // "the first tap did nothing". Say it is happening until the router
  // takes this screen away.
  final nav = Navigator.of(context, rootNavigator: true);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    useRootNavigator: true,
    builder: (_) => const PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(
          spacing: 16,
          children: [
            AppLoader(size: 7),
            Text('Signing out…'),
          ],
        ),
      ),
    ),
  );
  try {
    await ref.read(authProvider.notifier).signOut();
  } catch (_) {
    // Fall through: close the dialog so the person can try again.
    if (nav.mounted && nav.canPop()) nav.pop();
  }
}

/// The caller's presence in THIS workspace (online / away / busy / offline).
Future<void> _pickAvailability(BuildContext context, WidgetRef ref, String v) async {
      final chosen = await showModalBottomSheet<String>(
        context: context,
        builder: (c) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'Your status',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
                ),
              ),
              for (final e in availabilityLabels.entries)
                ListTile(
                  leading: AvailabilityDot(e.key, size: 14),
                  title: Text(e.value),
                  trailing: e.key == v
                      ? Icon(Icons.check, color: C.accent)
                      : null,
                  onTap: () => Navigator.pop(c, e.key),
                ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      );
      if (chosen == null || chosen == v) return;
      try {
        await setMyAvailability(ref.read(apiProvider), chosen);
        ref.invalidate(myAvailabilityProvider);
        ref.invalidate(teamProvider);
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Could not update your status. ${friendlyError(e)}',
              ),
            ),
          );
        }
      }
    }

/// The person and the workspace, on a white card: photo, name, email and
/// role, an Edit profile button, and the workspace (tap to switch).
/// Compact profile card: photo, name, email and role, with Edit on the
/// right (opens My profile). The workspace line appears only when there is
/// another workspace to switch to.
class _Header extends ConsumerWidget {
  const _Header({
    required this.name,
    required this.email,
    required this.role,
    required this.canSwitch,
    required this.onTap,
    required this.onEdit,
  });
  final String name; // workspace name
  final String? email;
  final String role;
  final bool canSwitch;
  final VoidCallback onTap;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(myProfileProvider).value;
    // C2-23: an agent with the campaign grants is a Campaign Manager here.
    final access = ref.watch(accessProvider).value;
    final roleText = ownRoleLabel(
      role,
      campaignManager: access?.createCampaigns ?? false,
      campaignApprover: access?.approveCampaigns ?? false,
    );
    return Container(
      decoration: cardDecoration(radius: 22),
      child: Column(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(22),
            onTap: onEdit,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                spacing: 14,
                children: [
                  const ProfileAvatar(size: 54),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 2,
                      children: [
                        Text(
                          p?.displayName ?? (email ?? ''),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                            color: C.fg,
                          ),
                        ),
                        if (email != null)
                          Text(
                            email!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 13, color: C.muted),
                          ),
                        if (roleText.isNotEmpty)
                          Container(
                            margin: const EdgeInsets.only(top: 4),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: C.surface2,
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              spacing: 5,
                              children: [
                                Icon(
                                  Icons.verified_user_outlined,
                                  size: 14,
                                  color: C.muted,
                                ),
                                Text(
                                  roleText,
                                  style: TextStyle(
                                    color: C.muted,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.edit_outlined, color: C.accent, size: 22),
                      Text(
                        'Edit',
                        style: TextStyle(
                          color: C.accent,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (canSwitch) ...[
            const Divider(height: 1),
            ListTile(
              leading: Icon(Icons.business_outlined, color: C.muted),
              title: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: const Text('Workspace · tap to switch'),
              trailing: const Icon(Icons.swap_horiz),
              onTap: onTap,
            ),
          ],
        ],
      ),
    );
  }
}

/// Sign out: full width and red, under the menu.
class _SignOutButton extends StatelessWidget {
  const _SignOutButton({required this.email, required this.onTap});
  final String? email;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: 'Sign out${email == null ? '' : ', $email'}',
    excludeSemantics: true,
    child: Material(
      color: C.surface,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: C.bad.withValues(alpha: 0.35)),
          ),
          child: Row(
            spacing: 14,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: C.badSoft,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(Icons.logout, color: C.bad, size: 22),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(
                      'Sign out',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: C.bad,
                      ),
                    ),
                    Text(
                      email ?? 'Sign out of this phone',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: C.muted, fontSize: 12.5),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}


