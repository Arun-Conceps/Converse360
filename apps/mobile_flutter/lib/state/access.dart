import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'auth.dart';

// The C2.0 three-role model (handoff section 2), on the client.
//
//   Management       owner / admin
//   Agent            everyone (a viewer is a read-only agent)
//   Campaign Manager owner / admin, or anyone granted `campaign_manager`
//
// What a person MAY do comes from GET /account/my-access, which the server
// computes from their role and grants (migration 114). This file only
// decides what to SHOW; every action is re-checked by the API, so a
// tampered client gains nothing (handoff section 11).

enum RoleView { management, agent, campaign }

extension RoleViewInfo on RoleView {
  String get label => switch (this) {
        RoleView.management => 'Management',
        RoleView.agent => 'Agent',
        RoleView.campaign => 'Campaign Manager',
      };
  String get blurb => switch (this) {
        RoleView.management => 'Team, analytics, billing and health',
        RoleView.agent => 'Inbox, contacts and your follow-ups',
        RoleView.campaign => 'Campaigns, audiences and reports',
      };
  IconData get icon => switch (this) {
        RoleView.management => Icons.business_center_outlined,
        RoleView.agent => Icons.support_agent,
        RoleView.campaign => Icons.campaign_outlined,
      };
  static RoleView? parse(String? s) => switch (s) {
        'management' => RoleView.management,
        'agent' => RoleView.agent,
        'campaign' => RoleView.campaign,
        _ => null,
      };
}

class Access {
  const Access({
    required this.role,
    required this.capabilities,
    required this.views,
    required this.manageTeam,
    required this.billing,
    required this.createCampaigns,
    required this.approveCampaigns,
    required this.reply,
  });
  final String role;
  final List<String> capabilities;
  final List<RoleView> views;
  final bool manageTeam;
  final bool billing;
  final bool createCampaigns;
  final bool approveCampaigns;
  final bool reply;

  /// The handoff's three roles are SEPARATE: each login gets exactly one
  /// view. (The prototype's role switcher is a demo device — handoff §10;
  /// production "should present only authorized roles".) Owner/Admin get
  /// Management, which reaches every module; a Campaign Manager or approver
  /// gets Campaign; everyone else Agent.
  static RoleView primaryView(
      {required bool manage, required bool create, required bool approve}) {
    if (manage) return RoleView.management;
    if (create || approve) return RoleView.campaign;
    return RoleView.agent;
  }

  /// Until the server answers: the narrowest view anybody may hold.
  static const fallback = Access(
    role: 'viewer',
    capabilities: [],
    views: [RoleView.agent],
    manageTeam: false,
    billing: false,
    createCampaigns: false,
    approveCampaigns: false,
    reply: false,
  );

  /// Pure: derive access from the base role alone (used before the API
  /// answers, and if it cannot be reached — never wider than the server).
  factory Access.fromRole(String? role) {
    final mgmt = role == 'owner' || role == 'admin';
    return Access(
      role: role ?? 'viewer',
      capabilities: const [],
      views: [mgmt ? RoleView.management : RoleView.agent],
      manageTeam: mgmt,
      billing: mgmt,
      createCampaigns: mgmt,
      approveCampaigns: mgmt,
      reply: role != null && role != 'viewer',
    );
  }

  factory Access.fromJson(Map<String, dynamic> j) {
    final can = (j['can'] as Map?)?.cast<String, dynamic>() ?? const {};
    return Access(
      role: '${j['role'] ?? 'viewer'}',
      capabilities: [for (final c in (j['capabilities'] as List? ?? const [])) '$c'],
      views: [
        primaryView(
            manage: can['manage_team'] == true,
            create: can['create_campaigns'] == true,
            approve: can['approve_campaigns'] == true)
      ],
      manageTeam: can['manage_team'] == true,
      billing: can['billing'] == true,
      createCampaigns: can['create_campaigns'] == true,
      approveCampaigns: can['approve_campaigns'] == true,
      reply: can['reply'] == true,
    );
  }
}

final accessProvider = FutureProvider<Access>((ref) async {
  final accountId = ref.watch(accountIdProvider);
  final role = ref.watch(authProvider.select((a) => a.workspace?.role));
  if (accountId == null) return Access.fallback;
  try {
    final j = await ref.read(apiProvider).request('GET', '/account/my-access')
        as Map<String, dynamic>;
    return Access.fromJson(j);
  } catch (_) {
    // An older API without /my-access: derive from the role, never wider.
    return Access.fromRole(role);
  }
});

/// Access as known right now (role-derived until the server answers).
Access currentAccess(WidgetRef ref) =>
    ref.watch(accessProvider).value ??
    Access.fromRole(ref.watch(authProvider).workspace?.role);

/// The role view on screen. Remembered per workspace; always one the person
/// is authorised for — an old choice that is no longer allowed falls back.
class RoleViewNotifier extends Notifier<RoleView?> {
  @override
  RoleView? build() {
    final accountId = ref.watch(accountIdProvider);
    if (accountId != null) _load(accountId);
    return null;
  }

  static String _key(String accountId) => 'c360.view.$accountId';

  Future<void> _load(String accountId) async {
    final p = await SharedPreferences.getInstance();
    final v = RoleViewInfo.parse(p.getString(_key(accountId)));
    if (v != null && ref.read(accountIdProvider) == accountId) state = v;
  }

  Future<void> set(RoleView v) async {
    state = v;
    final accountId = ref.read(accountIdProvider);
    if (accountId == null) return;
    final p = await SharedPreferences.getInstance();
    await p.setString(_key(accountId), v.name);
  }
}

final chosenViewProvider =
    NotifierProvider<RoleViewNotifier, RoleView?>(RoleViewNotifier.new);

/// Pure: the view to show given what was chosen and what is allowed.
RoleView effectiveView(RoleView? chosen, List<RoleView> allowed) {
  if (chosen != null && allowed.contains(chosen)) return chosen;
  return allowed.first;
}

final roleViewProvider = Provider<RoleView>((ref) {
  final access = ref.watch(accessProvider).value ??
      Access.fromRole(ref.watch(authProvider).workspace?.role);
  return effectiveView(ref.watch(chosenViewProvider), access.views);
});
