import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'screens/billing_screen.dart';
import 'screens/c2/payments_screen.dart';
import 'screens/c2/ai_models_screen.dart';
import 'screens/c2/analytics_screen.dart';
import 'screens/c2/campaign_screens.dart';
import 'screens/c2/credits_screen.dart';
import 'screens/c2/health_screen.dart';
import 'screens/c2/plan_screen.dart';
import 'screens/c2/support_screen.dart';
import 'screens/c2/tasks_screen.dart';
import 'screens/c2/team_screen.dart';
import 'screens/chat_screen.dart';
import 'screens/contact_screen.dart';
import 'screens/contacts_screen.dart';
import 'screens/deals_screen.dart';
import 'screens/notifications_screen.dart';
import 'screens/profile_screen.dart';
import 'screens/quick_replies_screen.dart';
import 'screens/home_screen.dart';
import 'screens/inbox_screen.dart';
import 'screens/more_screen.dart';
import 'screens/select_workspace_screen.dart';
import 'screens/send_screen.dart';
import 'screens/shell.dart';
import 'screens/new_broadcast_screen.dart';
import 'screens/scan_qr_screen.dart';
import 'screens/sign_in_screen.dart';
import 'screens/status_screens.dart';
import 'screens/workspace_tools_screen.dart';
import 'state/access.dart';
import 'state/auth.dart';

/// The auth state machine decides where the user may be; screens never
/// navigate on auth changes themselves.
/// Keeps the branded splash up for a beat even when the session resolves
/// instantly (signed out = no network call), so it is seen rather than flashed.
final splashHoldProvider = FutureProvider<void>(
  (_) => Future<void>.delayed(const Duration(milliseconds: 1600)),
);

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = ValueNotifier<int>(0);
  ref.listen(authProvider, (_, _) => refresh.value++);
  ref.listen(splashHoldProvider, (_, _) => refresh.value++);
  ref.listen(accessProvider, (_, _) => refresh.value++);
  ref.onDispose(refresh.dispose);

  return GoRouter(
    initialLocation: '/splash',
    refreshListenable: refresh,
    redirect: (context, state) {
      final a = ref.read(authProvider);
      final loc = state.matchedLocation;
      String? only(String path) => loc == path ? null : path;
      if (!ref.read(splashHoldProvider).hasValue) return only('/splash');
      switch (a.status) {
        case AuthStatus.loading:
          return only('/splash');
        case AuthStatus.signedOut:
          return only('/sign-in');
        case AuthStatus.noWorkspace:
        case AuthStatus.needsPick:
          return only('/select-workspace');
        case AuthStatus.error:
          return only('/error');
        case AuthStatus.ready:
          // A lapsed plan is read-only; billing happens on the web.
          if (a.workspace?.standing == 'lapsed') {
            return (loc == '/lapsed' || loc == '/select-workspace')
                ? null
                : '/lapsed';
          }
          const authOnly = {'/splash', '/sign-in', '/error', '/lapsed'};
          if (authOnly.contains(loc)) return '/home';
          // The handoff's permission matrix, for screens. The API enforces
          // the same rules; this only keeps people off pages that would
          // answer 403.
          final access = ref.read(accessProvider).value ??
              Access.fromRole(a.workspace?.role);
          return guardFor(loc, access) ? null : '/home';
      }
    },
    routes: [
      GoRoute(path: '/', redirect: (_, _) => '/home'),
      GoRoute(path: '/splash', builder: (_, _) => const SplashScreen()),
      GoRoute(path: '/sign-in', builder: (_, _) => const SignInScreen()),
      GoRoute(path: '/error', builder: (_, _) => const ErrorScreen()),
      GoRoute(path: '/lapsed', builder: (_, _) => const LapsedScreen()),
      GoRoute(
        path: '/select-workspace',
        builder: (_, _) => const SelectWorkspaceScreen(),
      ),
      GoRoute(
        path: '/broadcasts/new',
        builder: (_, _) => const NewBroadcastScreen(),
      ),
      GoRoute(path: '/scan-qr', builder: (_, _) => const ScanQrScreen()),
      GoRoute(path: '/deals', builder: (_, _) => const DealsScreen()),
      GoRoute(
        path: '/tools',
        builder: (_, s) => WorkspaceToolsScreen(
          initialTab: int.tryParse(s.uri.queryParameters['tab'] ?? '') ?? 0,
        ),
      ),
      GoRoute(path: '/profile', builder: (_, _) => const ProfileScreen()),
      GoRoute(
        path: '/notifications',
        builder: (_, _) => const NotificationsScreen(),
      ),
      GoRoute(path: '/billing', builder: (_, _) => const BillingScreen()),
      GoRoute(
          path: '/ai/models', builder: (_, _) => const AiModelsScreen()),
      GoRoute(
          path: '/billing/payments',
          builder: (_, _) => const PaymentsScreen()),
      // Business, campaign and help pages (opened from Home and More).
      GoRoute(path: '/tasks', builder: (_, _) => const TasksScreen()),
      GoRoute(path: '/team', builder: (_, _) => const TeamScreen()),
      GoRoute(
          path: '/analytics',
          builder: (_, st) => AnalyticsScreen(
              serviceQuality: st.uri.queryParameters['view'] == 'quality')),
      GoRoute(path: '/plan', builder: (_, _) => const PlanScreen()),
      GoRoute(path: '/credits', builder: (_, _) => const CreditsScreen()),
      GoRoute(path: '/health', builder: (_, _) => const HealthScreen()),
      GoRoute(path: '/support', builder: (_, _) => const SupportScreen()),
      GoRoute(path: '/reports', builder: (_, _) => const ReportsScreen()),
      GoRoute(path: '/audience', builder: (_, _) => const AudienceScreen()),
      GoRoute(path: '/approvals', builder: (_, _) => const ApprovalsScreen()),
      GoRoute(
        path: '/quick-replies',
        builder: (_, _) => const QuickRepliesScreen(),
      ),
      GoRoute(
        path: '/contact/:id',
        builder: (_, s) => ContactScreen(contactId: s.pathParameters['id']!),
      ),
      GoRoute(
        path: '/chat/:id',
        builder: (_, s) => ChatScreen(conversationId: s.pathParameters['id']!),
      ),
      // Branch order is `Branch` in screens/shell.dart; each role view shows
      // five of them (C2.0 handoff section 3).
      StatefulShellRoute.indexedStack(
        builder: (_, _, shell) => AppShell(shell: shell),
        branches: [
          StatefulShellBranch(routes: [
            GoRoute(path: '/home', builder: (_, _) => const HomeScreen()),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(path: '/inbox', builder: (_, _) => const InboxScreen()),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(path: '/contacts', builder: (_, _) => const ContactsScreen()),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(path: '/a/tasks', builder: (_, _) => const TasksScreen()),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(path: '/m/team', builder: (_, _) => const TeamScreen()),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(path: '/m/analytics', builder: (_, _) => const AnalyticsScreen()),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(path: '/m/billing', builder: (_, _) => const PlanScreen()),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(path: '/send', builder: (_, _) => const SendScreen()),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(path: '/c/audience', builder: (_, _) => const AudienceScreen()),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(path: '/c/reports', builder: (_, _) => const ReportsScreen()),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(path: '/more', builder: (_, _) => const MoreScreen()),
          ]),
        ],
      ),
    ],
  );
});


/// Pure: may this person open `loc`? (C2.0 handoff section 2.)
bool guardFor(String loc, Access a) {
  bool under(String p) => loc == p || loc.startsWith('$p/');
  if (under('/team') || under('/m/team') || under('/plan') ||
      under('/m/billing') || under('/credits') || under('/health') ||
      under('/billing')) {
    return a.manageTeam;
  }
  if (under('/broadcasts/new')) return a.createCampaigns;
  if (under('/approvals')) return a.createCampaigns || a.approveCampaigns;
  if (under('/reports') || under('/c/reports') || under('/audience') ||
      under('/c/audience') || under('/send')) {
    return a.createCampaigns || a.approveCampaigns;
  }
  return true;
}
