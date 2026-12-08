import 'package:converse360/router.dart';
import 'package:converse360/screens/shell.dart';
import 'package:converse360/state/access.dart';
import 'package:flutter_test/flutter_test.dart';

/// The C2.0 handoff permission matrix, as the phone applies it. The server
/// enforces the same rules; these pin that the app does not offer what the
/// server will refuse.
void main() {
  group('Access.fromRole (fallback when /account/my-access is unreachable)', () {
    test('owner and admin get all three views', () {
      for (final r in ['owner', 'admin']) {
        final a = Access.fromRole(r);
        expect(a.views, [RoleView.management, RoleView.agent, RoleView.campaign]);
        expect(a.manageTeam, isTrue);
        expect(a.createCampaigns, isTrue);
      }
    });
    test('agent gets only the agent view and no campaign creation', () {
      final a = Access.fromRole('agent');
      expect(a.views, [RoleView.agent]);
      expect(a.createCampaigns, isFalse);
      expect(a.manageTeam, isFalse);
      expect(a.reply, isTrue);
    });
    test('viewer cannot reply', () {
      expect(Access.fromRole('viewer').reply, isFalse);
    });
  });

  test('Access.fromJson reads views and ignores unknown ones', () {
    final a = Access.fromJson({
      'role': 'agent',
      'capabilities': ['campaign_manager'],
      'can': {'create_campaigns': true, 'reply': true},
      'views': ['agent', 'campaign', 'nonsense'],
    });
    expect(a.views, [RoleView.agent, RoleView.campaign]);
    expect(a.createCampaigns, isTrue);
  });

  test('effectiveView never shows a view the person is not allowed', () {
    expect(effectiveView(RoleView.management, const [RoleView.agent]),
        RoleView.agent);
    expect(effectiveView(null, const [RoleView.management, RoleView.agent]),
        RoleView.management);
    expect(
        effectiveView(
            RoleView.campaign, const [RoleView.agent, RoleView.campaign]),
        RoleView.campaign);
  });

  test('every view has five tabs, starting with Home and ending with More', () {
    for (final v in RoleView.values) {
      final t = tabsFor(v);
      expect(t.length, 5);
      expect(t.first, Branch.home);
      expect(t.last, Branch.more);
    }
    expect(tabsFor(RoleView.agent), contains(Branch.inbox));
    expect(tabsFor(RoleView.management), contains(Branch.team));
    expect(tabsFor(RoleView.campaign), contains(Branch.campaigns));
  });

  group('guardFor', () {
    final agent = Access.fromRole('agent');
    final admin = Access.fromRole('admin');
    test('agent is kept out of team, billing and campaigns', () {
      for (final loc in [
        '/team',
        '/m/team',
        '/plan',
        '/m/billing',
        '/credits',
        '/broadcasts/new',
        '/approvals',
        '/c/reports',
      ]) {
        expect(guardFor(loc, agent), isFalse, reason: loc);
      }
      expect(guardFor('/inbox', agent), isTrue);
      expect(guardFor('/a/tasks', agent), isTrue);
    });
    test('admin may open all of them', () {
      for (final loc in ['/m/team', '/plan', '/broadcasts/new', '/approvals']) {
        expect(guardFor(loc, admin), isTrue, reason: loc);
      }
    });
    test('an approver-only agent reviews but cannot create', () {
      final approver = Access.fromJson({
        'role': 'agent',
        'capabilities': ['campaign_approver'],
        'can': {'approve_campaigns': true, 'reply': true},
        'views': ['agent', 'campaign'],
      });
      expect(guardFor('/approvals', approver), isTrue);
      expect(guardFor('/broadcasts/new', approver), isFalse);
    });
  });
}
