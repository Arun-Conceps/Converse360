import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/api.dart';
import 'auth.dart';
import 'data.dart';

// Data for the C2.0 role workspaces. Two sources, chosen per table:
// - apps/api for anything with a role rule or a secret next to it (members
//   and their emails, invitations, credits, the WhatsApp connection);
// - Supabase under RLS for plain workspace rows, and then every query names
//   the active workspace (RLS scopes to MEMBERSHIPS, not to one workspace).
//
// Nothing here invents a figure. A metric the backend does not record (first
// reply SLA, CSAT) comes from the API's derived figures (state/data_ops.dart).

// ---- team -------------------------------------------------------------------

class Member {
  const Member({
    required this.userId,
    required this.name,
    required this.role,
    this.email,
    this.joinedAt,
    this.availability = 'online',
    this.suspendedAt,
    this.capabilities = const [],
  });
  final String userId;
  final String name;
  final String role; // owner | admin | agent | viewer
  final String? email; // null unless the caller is admin+
  final DateTime? joinedAt;
  /// online | away | busy | offline (migration 112), per workspace.
  final String availability;
  /// Migration 113: a paused membership. Null = active.
  final DateTime? suspendedAt;
  bool get suspended => suspendedAt != null;
  /// Migration 114: extra permissions on an agent membership
  /// (campaign_manager, campaign_approver).
  final List<String> capabilities;

  factory Member.fromJson(Map<String, dynamic> j) {
    final name = (j['full_name'] as String?)?.trim() ?? '';
    final email = j['email'] as String?;
    return Member(
      userId: j['user_id'] as String,
      name: name.isNotEmpty ? name : (email ?? 'Teammate'),
      role: (j['role'] as String?) ?? 'agent',
      email: email,
      joinedAt: DateTime.tryParse('${j['joined_at']}'),
      availability: (j['availability'] as String?) ?? 'online',
      suspendedAt: DateTime.tryParse('${j['suspended_at']}'),
      capabilities: [
        for (final c in (j['capabilities'] as List? ?? const [])) '$c'
      ],
    );
  }
}

/// GET /account/members: the API hides emails from non-admins, which a
/// direct `profiles` read would not.
final teamProvider = FutureProvider.autoDispose<List<Member>>((ref) async {
  final accountId = ref.watch(accountIdProvider);
  if (accountId == null) return const [];
  final res = await ref.read(apiProvider).request('GET', '/account/members')
      as Map<String, dynamic>;
  return (res['members'] as List)
      .map((e) => Member.fromJson(e as Map<String, dynamic>))
      .toList();
});

class Invitation {
  const Invitation(
      {required this.id, required this.role, this.label, this.expiresAt});
  final String id;
  final String role;
  final String? label;
  final DateTime? expiresAt;
}

/// Pending invite links (admin+; a 403 for anyone else reads as "none").
final invitationsProvider =
    FutureProvider.autoDispose<List<Invitation>>((ref) async {
  final accountId = ref.watch(accountIdProvider);
  if (accountId == null) return const [];
  try {
    final res = await ref.read(apiProvider).request('GET', '/account/invitations')
        as Map<String, dynamic>;
    final list = (res['invitations'] as List?) ?? const [];
    return list.map((e) {
      final j = e as Map<String, dynamic>;
      return Invitation(
        id: j['id'] as String,
        role: (j['role'] as String?) ?? 'agent',
        label: j['label'] as String?,
        expiresAt: DateTime.tryParse('${j['expires_at']}'),
      );
    }).toList();
  } on ApiException catch (e) {
    if (e.status == 403) return const [];
    rethrow;
  }
});

/// Conversations per assignee for the whole workspace: what "handled" means
/// on the Team screen. Open = not closed.
class Load {
  const Load(this.open, this.total);
  final int open, total;
}

final assignmentLoadProvider =
    FutureProvider.autoDispose<Map<String, Load>>((ref) async {
  final accountId = ref.watch(accountIdProvider);
  if (accountId == null) return const {};
  final rows = await sb
      .from('conversations')
      .select('assigned_agent_id, status')
      .eq('account_id', accountId)
      .not('assigned_agent_id', 'is', null)
      .limit(10000);
  final open = <String, int>{}, total = <String, int>{};
  for (final r in rows) {
    final id = r['assigned_agent_id'] as String;
    total[id] = (total[id] ?? 0) + 1;
    if (r['status'] != 'closed') open[id] = (open[id] ?? 0) + 1;
  }
  return {for (final id in total.keys) id: Load(open[id] ?? 0, total[id]!)};
});

// ---- workspace plan (GET /onboarding: the WORKSPACE's subscription) ---------
//
// Not GET /subscription: that is the CURRENT USER's row, so every teammate of
// a paying workspace would see "no plan".

class PlanInfo {
  const PlanInfo({
    this.planName,
    this.displayName,
    this.status,
    this.trialEndsAt,
    this.priceMonthly,
    this.seatLimit,
    this.isOwner = false,
    this.ownerName,
    this.plans = const [],
  });
  final String? planName;
  final String? displayName;
  final String? status;
  final DateTime? trialEndsAt;
  final num? priceMonthly;
  final int? seatLimit; // null = unlimited / unknown
  final bool isOwner;
  final String? ownerName;
  final List<PlanOption> plans;
}

class PlanOption {
  const PlanOption(this.name, this.displayName, this.priceMonthly,
      this.maxTeamMembers, this.enquiryOnly);
  final String name;
  final String displayName;
  final num priceMonthly;
  final int? maxTeamMembers;
  final bool enquiryOnly;
}

final planInfoProvider = FutureProvider.autoDispose<PlanInfo>((ref) async {
  final accountId = ref.watch(accountIdProvider);
  if (accountId == null) return const PlanInfo();
  final j =
      await ref.read(apiProvider).request('GET', '/onboarding') as Map<String, dynamic>;
  final sub = j['subscription'] as Map<String, dynamic>?;
  final plans = ((j['plans'] as List?) ?? const [])
      .map((e) => e as Map<String, dynamic>)
      .map((p) => PlanOption(
            p['name'] as String,
            (p['displayName'] as String?) ?? p['name'] as String,
            (p['priceMonthly'] as num?) ?? 0,
            (p['maxTeamMembers'] as num?)?.toInt(),
            p['isEnquiryOnly'] == true,
          ))
      .toList();
  final name = sub?['planName'] as String?;
  final current = plans.where((p) => p.name == name);
  return PlanInfo(
    planName: name,
    displayName: sub?['planDisplayName'] as String?,
    status: sub?['status'] as String?,
    trialEndsAt: DateTime.tryParse('${sub?['trialEndsAt']}'),
    priceMonthly: sub?['priceMonthly'] as num?,
    seatLimit: current.isEmpty ? null : current.first.maxTeamMembers,
    isOwner: (j['viewer'] as Map?)?['isOwner'] == true,
    ownerName: (j['owner'] as Map?)?['name'] as String?,
    plans: plans,
  );
});

// ---- AI credits ---------------------------------------------------------------

class Credits {
  const Credits({
    required this.balance,
    required this.low,
    required this.mode,
    required this.lifetimePurchased,
    required this.lifetimeConsumed,
    this.packs = const [],
  });
  final int balance;
  final bool low;
  final String mode; // platform | byok
  final int lifetimePurchased, lifetimeConsumed;
  final List<CreditPack> packs;
  bool get ownKey => mode == 'byok';
}

class CreditPack {
  const CreditPack(this.name, this.credits, this.priceMinor, this.currency,
      {this.badge});
  final String name;
  final int credits;
  final int priceMinor; // minor units, never a float
  final String currency;
  final String? badge;
}

int _int(Object? v) => (v as num?)?.toInt() ?? 0;

final creditsProvider = FutureProvider.autoDispose<Credits>((ref) async {
  ref.watch(accountIdProvider);
  final j = await ref.read(apiProvider).request('GET', '/ai/credits')
      as Map<String, dynamic>;
  return Credits(
    balance: _int(j['balance']),
    low: j['low'] == true,
    mode: (j['credit_mode'] as String?) ?? 'platform',
    lifetimePurchased: _int(j['lifetime_purchased']),
    lifetimeConsumed: _int(j['lifetime_consumed']),
    packs: ((j['packs'] as List?) ?? const [])
        .map((e) => e as Map<String, dynamic>)
        .map((p) => CreditPack(
              (p['display_name'] as String?) ?? '${p['credits']} credits',
              _int(p['credits']),
              _int(p['price_minor']),
              (p['currency'] as String?) ?? 'INR',
              badge: p['badge'] as String?,
            ))
        .toList(),
  );
});

class LedgerEntry {
  const LedgerEntry(this.delta, this.balanceAfter, this.reason, this.feature,
      this.createdAt);
  final int delta, balanceAfter;
  final String reason;
  final String? feature;
  final DateTime createdAt;
}

/// Admin+ (it is a billing record); a 403 reads as "no history to show".
final ledgerProvider =
    FutureProvider.autoDispose<List<LedgerEntry>>((ref) async {
  ref.watch(accountIdProvider);
  try {
    final j = await ref.read(apiProvider)
        .request('GET', '/ai/credits/ledger?limit=200') as Map<String, dynamic>;
    return ((j['entries'] as List?) ?? const [])
        .map((e) => e as Map<String, dynamic>)
        .map((e) => LedgerEntry(
              _int(e['delta']),
              _int(e['balance_after']),
              (e['reason'] as String?) ?? '',
              e['feature'] as String?,
              DateTime.tryParse('${e['created_at']}') ?? DateTime.now(),
            ))
        .toList();
  } on ApiException catch (e) {
    if (e.status == 403) return const [];
    rethrow;
  }
});

// ---- account health -------------------------------------------------------------

class WhatsAppHealth {
  const WhatsAppHealth({
    required this.connected,
    this.phone,
    this.name,
    this.quality,
    this.message,
    this.reason,
  });
  final bool connected;
  final String? phone, name, quality, message, reason;
}

/// GET /whatsapp/config validates the stored token with Meta server-side; the
/// phone never sees a token.
final whatsappHealthProvider =
    FutureProvider.autoDispose<WhatsAppHealth>((ref) async {
  ref.watch(accountIdProvider);
  final j = await ref.read(apiProvider).request('GET', '/whatsapp/config')
      as Map<String, dynamic>;
  final info = j['phone_info'] as Map<String, dynamic>?;
  return WhatsAppHealth(
    connected: j['connected'] == true,
    phone: info?['display_phone_number'] as String?,
    name: info?['verified_name'] as String?,
    quality: info?['quality_rating'] as String?,
    message: j['message'] as String?,
    reason: j['reason'] as String?,
  );
});

/// When a customer message last arrived on any channel: the evidence that
/// inbound webhooks are flowing (there is no webhook failure counter to read).
final lastInboundProvider = FutureProvider.autoDispose<DateTime?>((ref) async {
  final accountId = ref.watch(accountIdProvider);
  if (accountId == null) return null;
  final rows = await sb
      .from('conversations')
      .select('last_inbound_at')
      .eq('account_id', accountId)
      .not('last_inbound_at', 'is', null)
      .order('last_inbound_at', ascending: false)
      .limit(1);
  return rows.isEmpty
      ? null
      : DateTime.tryParse('${rows.first['last_inbound_at']}');
});

// ---- analytics ------------------------------------------------------------------

enum Period { today, week, month }

extension PeriodInfo on Period {
  String get label => switch (this) {
        Period.today => 'Today',
        Period.week => '7 days',
        Period.month => '30 days',
      };

  DateTime start(DateTime now) => switch (this) {
        Period.today => DateTime(now.year, now.month, now.day),
        Period.week => DateTime(now.year, now.month, now.day)
            .subtract(const Duration(days: 6)),
        Period.month => DateTime(now.year, now.month, now.day)
            .subtract(const Duration(days: 29)),
      };
}

class Bar {
  const Bar(this.label, this.value);
  final String label;
  final int value;
}

class Analytics {
  const Analytics({
    required this.period,
    required this.conversations,
    required this.closed,
    required this.newContacts,
    required this.openNow,
    required this.byChannel,
    required this.byAgent,
    required this.trend,
  });
  final Period period;
  final int conversations; // started in the period
  final int closed; // of those, now closed
  final int newContacts;
  final int openNow; // whole workspace, right now
  final Map<String, int> byChannel;
  final Map<String, int> byAgent; // assigned_agent_id -> started in period
  final List<Bar> trend;
}

const _days = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

final analyticsProvider =
    FutureProvider.autoDispose.family<Analytics, Period>((ref, period) async {
  final accountId = ref.watch(accountIdProvider);
  final now = DateTime.now();
  final from = period.start(now);
  if (accountId == null) {
    return Analytics(
        period: period,
        conversations: 0,
        closed: 0,
        newContacts: 0,
        openNow: 0,
        byChannel: const {},
        byAgent: const {},
        trend: const []);
  }
  final iso = from.toUtc().toIso8601String();
  final results = await Future.wait<Object>([
    sb
        .from('conversations')
        .select('channel, status, assigned_agent_id, created_at')
        .eq('account_id', accountId)
        .gte('created_at', iso)
        .limit(20000),
    sb
        .from('contacts')
        .count(CountOption.exact)
        .eq('account_id', accountId)
        .gte('created_at', iso),
    sb
        .from('conversations')
        .count(CountOption.exact)
        .eq('account_id', accountId)
        .neq('status', 'closed'),
  ]);
  final rows = results[0] as List<Map<String, dynamic>>;

  final byChannel = <String, int>{}, byAgent = <String, int>{};
  var closed = 0;
  final created = <DateTime>[];
  for (final r in rows) {
    final ch = (r['channel'] as String?) ?? 'whatsapp';
    byChannel[ch] = (byChannel[ch] ?? 0) + 1;
    final a = r['assigned_agent_id'] as String?;
    if (a != null) byAgent[a] = (byAgent[a] ?? 0) + 1;
    if (r['status'] == 'closed') closed++;
    final t = DateTime.tryParse('${r['created_at']}');
    if (t != null) created.add(t.toLocal());
  }

  // Buckets: today by 4-hour block, a week by day, a month by 5-day block.
  final trend = <Bar>[];
  switch (period) {
    case Period.today:
      for (var b = 0; b < 6; b++) {
        trend.add(Bar('${b * 4}h',
            created.where((t) => t.hour ~/ 4 == b && !t.isBefore(from)).length));
      }
    case Period.week:
      for (var d = 0; d < 7; d++) {
        final day = from.add(Duration(days: d));
        trend.add(Bar(
            _days[day.weekday - 1],
            created
                .where((t) =>
                    t.year == day.year && t.month == day.month && t.day == day.day)
                .length));
      }
    case Period.month:
      for (var b = 0; b < 6; b++) {
        final s = from.add(Duration(days: b * 5));
        final e = s.add(const Duration(days: 5));
        trend.add(Bar('${s.day}/${s.month}',
            created.where((t) => !t.isBefore(s) && t.isBefore(e)).length));
      }
  }

  return Analytics(
    period: period,
    conversations: rows.length,
    closed: closed,
    newContacts: results[1] as int,
    openNow: results[2] as int,
    byChannel: byChannel,
    byAgent: byAgent,
    trend: trend,
  );
});

// ---- audience -------------------------------------------------------------------

class AudienceStats {
  const AudienceStats(this.total, this.optedOut);
  final int total, optedOut;
  int get reachable => total - optedOut;
}

final audienceStatsProvider =
    FutureProvider.autoDispose<AudienceStats>((ref) async {
  final accountId = ref.watch(accountIdProvider);
  if (accountId == null) return const AudienceStats(0, 0);
  final r = await Future.wait([
    sb.from('contacts').count(CountOption.exact).eq('account_id', accountId),
    sb
        .from('contacts')
        .count(CountOption.exact)
        .eq('account_id', accountId)
        .not('opted_out_at', 'is', null),
  ]);
  return AudienceStats(r[0], r[1]);
});

final totalContactsProvider = FutureProvider.autoDispose<int>((ref) async {
  final s = await ref.watch(audienceStatsProvider.future);
  return s.total;
});
