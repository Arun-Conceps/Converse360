import 'dart:async';

import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/api.dart';
import 'auth.dart';
import 'data.dart';
import 'data_ops.dart' show ResponseTimes, CsatSummary;

// Data for the C2.0 role workspaces. Two sources, chosen per table:
// - apps/api for anything with a role rule or a secret next to it (members
//   and their emails, invitations, credits, the WhatsApp connection);
// - Supabase under RLS for plain workspace rows, and then every query names
//   the active workspace (RLS scopes to MEMBERSHIPS, not to one workspace).
//
// Nothing here invents a figure. A metric the backend does not record (first
// reply SLA, CSAT) comes from the API's derived figures (state/data_ops.dart).

// ---- team -------------------------------------------------------------------

/// Migration 024's rule, as the web's `lib/presence.ts` has it: a heartbeat
/// older than this means the person is not using Converse360 anywhere.
const presenceOfflineAfter = Duration(seconds: 75);

/// Pure: the status the team sees. QA-15: availability is a status people
/// SET (default 'online', migration 112) and was shown on its own, so
/// everybody read as Online whether or not they had the app open. Presence
/// (`member_presence`, heartbeated by the web and now the phone) decides
/// whether they are here at all; their chosen status only applies if so.
String shownAvailabilityOf(
  String chosen,
  DateTime? lastSeen, {
  required bool suspended,
  DateTime? now,
}) {
  if (suspended || lastSeen == null) return 'offline';
  final age = (now ?? DateTime.now()).difference(lastSeen);
  if (age > presenceOfflineAfter) return 'offline';
  return chosen;
}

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
    this.departmentId,
    this.inboxScope = 'all',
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
  /// Migration 117: which team they sit in, and which chats they see
  /// (all | department | assigned). Owners and admins always see everything.
  final String? departmentId;
  final String inboxScope;

  factory Member.fromJson(Map<String, dynamic> j) {
    final name = (j['full_name'] as String?)?.trim() ?? '';
    final email = j['email'] as String?;
    final mail = email?.trim() ?? '';
    return Member(
      userId: j['user_id'] as String,
      name: name.isNotEmpty ? name : (mail.isNotEmpty ? mail : 'Teammate'),
      role: (j['role'] as String?) ?? 'agent',
      email: email,
      joinedAt: DateTime.tryParse('${j['joined_at']}'),
      availability: (j['availability'] as String?) ?? 'online',
      suspendedAt: DateTime.tryParse('${j['suspended_at']}'),
      capabilities: [
        for (final c in (j['capabilities'] as List? ?? const [])) '$c'
      ],
      departmentId: j['department_id'] as String?,
      inboxScope: (j['inbox_scope'] as String?) ?? 'all',
    );
  }
}

/// When each teammate's phone or browser last checked in, for the ACTIVE
/// workspace (presence is per workspace since 095). Re-read on every change
/// and every 30 s, because "offline" is staleness: it arrives by time
/// passing, not by a row changing.
final presenceProvider =
    FutureProvider.autoDispose<Map<String, DateTime>>((ref) async {
  final accountId = ref.watch(accountIdProvider);
  if (accountId == null) return const {};
  refetchOnChange(ref,
      channel: 'presence:$accountId',
      table: 'member_presence',
      column: 'account_id',
      value: accountId);
  final t = Timer(const Duration(seconds: 30), ref.invalidateSelf);
  ref.onDispose(t.cancel);
  final rows = await sb
      .from('member_presence')
      .select('user_id, last_seen_at')
      .eq('account_id', accountId);
  return {
    for (final r in rows)
      r['user_id'] as String: ?DateTime.tryParse('${r['last_seen_at']}'),
  };
});

/// Keeps THIS person present in the active workspace while the app is in
/// the foreground: the web's heartbeat (presence-heartbeat.tsx), every 30 s.
/// Backgrounded, it stops, and the team sees Offline within 75 s.
final presenceHeartbeatProvider = Provider<void>((ref) {
  final accountId = ref.watch(accountIdProvider);
  if (accountId == null) return;
  Future<void> beat() async {
    try {
      await sb.rpc('touch_presence',
          params: {'p_status': 'online', 'p_account_id': accountId});
    } catch (_) {
      // Presence is cosmetic; never surface a failed heartbeat.
    }
  }

  Timer? timer;
  void start() {
    timer?.cancel();
    beat();
    timer = Timer.periodic(const Duration(seconds: 30), (_) => beat());
  }

  start();
  final life = AppLifecycleListener(
    onResume: start,
    onPause: () => timer?.cancel(),
  );
  ref.onDispose(() {
    timer?.cancel();
    life.dispose();
  });
});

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

// ---- departments (migration 117) --------------------------------------------

class Department {
  const Department(
      {required this.id,
      required this.name,
      this.members = 0,
      this.openConversations = 0});
  final String id;
  final String name;
  final int members;
  final int openConversations;

  factory Department.fromJson(Map<String, dynamic> j) => Department(
        id: j['id'] as String,
        name: (j['name'] as String?) ?? 'Department',
        members: (j['members'] as num?)?.toInt() ?? 0,
        openConversations: (j['open_conversations'] as num?)?.toInt() ?? 0,
      );
}

/// GET /account/departments. An API without the route (older build) reads
/// as "no departments" rather than an error on every screen that asks.
final departmentsProvider =
    FutureProvider.autoDispose<List<Department>>((ref) async {
  final accountId = ref.watch(accountIdProvider);
  if (accountId == null) return const [];
  try {
    final res = await ref.read(apiProvider).request('GET', '/account/departments')
        as Map<String, dynamic>;
    return [
      for (final d in (res['departments'] as List? ?? const []))
        Department.fromJson(d as Map<String, dynamic>)
    ];
  } on ApiException catch (e) {
    if (e.status == 404) return const [];
    rethrow;
  }
});

const inboxScopes = ['all', 'department', 'assigned'];

String inboxScopeLabel(String s) => switch (s) {
      'department' => 'Their department',
      'assigned' => 'Assigned to them',
      _ => 'All conversations',
    };

String inboxScopeHint(String s) => switch (s) {
      'department' =>
        'Chats in their department, the shared queue and anything assigned to them',
      'assigned' => 'Only chats assigned to them',
      _ => 'Every conversation in the workspace',
    };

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

  /// What to tell a customer, in plain words, chosen by [reason].
  ///
  /// The server's `message` is NOT shown: it can carry internals (an API
  /// before the QA-03 fix named an environment variable in it) or Meta's raw
  /// error text. The reason codes are a stable contract; the text is ours.
  String? get summary {
    if (connected) {
      return reason == 'meta_unreachable'
          ? 'Connected. Meta could not be reached just now to refresh the details.'
          : phone;
    }
    return switch (reason) {
      'no_config' => 'No WhatsApp number connected yet. Connect one on the web.',
      'token_corrupted' =>
        'The connection needs to be set up again. Reconnect your number on the web.',
      'meta_api_error' =>
        'Meta no longer accepts the saved access. Reconnect your number on the web.',
      'config_unavailable' =>
        'We could not read the WhatsApp settings. Try again shortly.',
      _ => 'WhatsApp is not connected. Check it on the web.',
    };
  }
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

  /// The preset as a whole-day range ending tonight. Day-granular so the
  /// provider key stays equal across rebuilds within a day.
  DateSpan span([DateTime? now]) {
    final n = now ?? DateTime.now();
    final today = DateTime(n.year, n.month, n.day);
    return DateSpan(start(n), today.add(const Duration(days: 1)), label);
  }
}

/// A local-time range, start inclusive and end EXCLUSIVE, whole days.
/// M03's "Today / 7 days / 30 days / custom" are all one of these.
class DateSpan {
  DateSpan(DateTime start, DateTime end, this.label)
      : start = DateTime(start.year, start.month, start.day),
        end = DateTime(end.year, end.month, end.day);

  /// From a date picker: both days included.
  factory DateSpan.inclusive(DateTime first, DateTime last) {
    final s = DateTime(first.year, first.month, first.day);
    final e = DateTime(last.year, last.month, last.day)
        .add(const Duration(days: 1));
    String f(DateTime d) => '${d.day}/${d.month}';
    final l = DateTime(last.year, last.month, last.day);
    return DateSpan(s, e, s == l ? f(s) : '${f(s)} - ${f(l)}');
  }

  final DateTime start, end;
  final String label;

  int get days => end.difference(start).inHours ~/ 24;

  @override
  bool operator ==(Object other) =>
      other is DateSpan && other.start == start && other.end == end;
  @override
  int get hashCode => Object.hash(start, end);
}

class Bar {
  const Bar(this.label, this.value);
  final String label;
  final int value;
}

class Analytics {
  const Analytics({
    required this.span,
    required this.conversations,
    required this.closed,
    required this.newContacts,
    required this.openNow,
    required this.byChannel,
    required this.byAgent,
    required this.trend,
  });
  final DateSpan span;
  final int conversations; // started in the range
  final int closed; // of those, now closed
  final int newContacts;
  final int openNow; // whole workspace, right now
  final Map<String, int> byChannel;
  final Map<String, int> byAgent; // assigned_agent_id -> started in range
  final List<Bar> trend;
}

const _days = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

/// Trend buckets for any range: one day → 4-hour blocks, up to two weeks
/// → one bar per day, longer → six equal blocks. Pure, pinned by tests.
List<Bar> trendBuckets(DateSpan span, List<DateTime> created) {
  final bars = <Bar>[];
  final days = span.days;
  if (days <= 1) {
    for (var b = 0; b < 6; b++) {
      bars.add(Bar(
          '${b * 4}h',
          created
              .where((t) =>
                  !t.isBefore(span.start) &&
                  t.isBefore(span.end) &&
                  t.hour ~/ 4 == b)
              .length));
    }
  } else if (days <= 14) {
    for (var d = 0; d < days; d++) {
      final day = span.start.add(Duration(days: d));
      final next = day.add(const Duration(days: 1));
      bars.add(Bar(days <= 7 ? _days[day.weekday - 1] : '${day.day}',
          created.where((t) => !t.isBefore(day) && t.isBefore(next)).length));
    }
  } else {
    final step = (days / 6).ceil();
    for (var b = 0; b < 6; b++) {
      final s = span.start.add(Duration(days: b * step));
      if (!s.isBefore(span.end)) break;
      var e = s.add(Duration(days: step));
      if (e.isAfter(span.end)) e = span.end;
      bars.add(Bar('${s.day}/${s.month}',
          created.where((t) => !t.isBefore(s) && t.isBefore(e)).length));
    }
  }
  return bars;
}

/// The figures as CSV, for M03's export. Every row says what it counts.
///
/// C2-08: service quality (response time, CSAT) is part of the export when
/// it has loaded — it was on screen and missing from the file.
String analyticsCsv(Analytics a, Map<String, String> agentNames,
    {ResponseTimes? rt, CsatSummary? csat}) {
  String q(String v) => '"${v.replaceAll('"', '""')}"';
  String d(DateTime t) =>
      '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';
  final last = a.span.end.subtract(const Duration(days: 1));
  final out = StringBuffer()
    ..writeln('section,metric,value')
    ..writeln('range,from,${d(a.span.start)}')
    ..writeln('range,to (inclusive),${d(last)}')
    ..writeln('summary,conversations started,${a.conversations}')
    ..writeln('summary,of those now closed,${a.closed}')
    ..writeln('summary,new contacts,${a.newContacts}')
    ..writeln('summary,open right now (whole workspace),${a.openNow}');
  for (final e in a.byChannel.entries) {
    out.writeln('channel,${q(e.key)},${e.value}');
  }
  for (final e in a.byAgent.entries) {
    out.writeln(
        'agent,${q(agentNames[e.key] ?? 'Former teammate')},${e.value}');
  }
  for (final b in a.trend) {
    out.writeln('trend,${q(b.label)},${b.value}');
  }
  String n(num? v) => v == null ? '' : '$v';
  if (rt != null) {
    out
      ..writeln('service quality,customer turns started,${rt.turns}')
      ..writeln('service quality,turns answered,${rt.answered}')
      ..writeln('service quality,unanswered in this period,${rt.waiting}')
      ..writeln('service quality,answered first by AI agent,${rt.byBot}')
      ..writeln('service quality,median first response (minutes),${n(rt.medianMinutes)}')
      ..writeln('service quality,average first response (minutes),${n(rt.avgMinutes)}')
      ..writeln('service quality,answered within ${rt.targetMinutes} min (%),${n(rt.withinTargetPct)}');
    for (final p in rt.byAgent) {
      out.writeln(
          'response time by teammate,${q(p.name)},${n(p.medianMinutes)}');
    }
  }
  if (csat != null) {
    out
      ..writeln('csat,ratings requested,${csat.requested}')
      ..writeln('csat,ratings received,${csat.rated}')
      ..writeln('csat,average score (1-5),${n(csat.avgScore)}')
      ..writeln('csat,satisfied (%),${n(csat.csatPct)}');
  }
  return out.toString();
}

final analyticsProvider =
    FutureProvider.autoDispose.family<Analytics, DateSpan>((ref, span) async {
  final accountId = ref.watch(accountIdProvider);
  if (accountId == null) {
    return Analytics(
        span: span,
        conversations: 0,
        closed: 0,
        newContacts: 0,
        openNow: 0,
        byChannel: const {},
        byAgent: const {},
        trend: const []);
  }
  final from = span.start.toUtc().toIso8601String();
  final to = span.end.toUtc().toIso8601String();
  final results = await Future.wait<Object>([
    sb
        .from('conversations')
        .select('channel, status, assigned_agent_id, created_at')
        .eq('account_id', accountId)
        .gte('created_at', from)
        .lt('created_at', to)
        .limit(20000),
    sb
        .from('contacts')
        .count(CountOption.exact)
        .eq('account_id', accountId)
        .gte('created_at', from)
        .lt('created_at', to),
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

  return Analytics(
    span: span,
    conversations: rows.length,
    closed: closed,
    newContacts: results[1] as int,
    openNow: results[2] as int,
    byChannel: byChannel,
    byAgent: byAgent,
    trend: trendBuckets(span, created),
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
