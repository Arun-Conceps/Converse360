import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api.dart';
import 'auth.dart';

// C2.0 operations backed by the endpoints added in migration 112 and the
// support desk tables of migration 098. Everything goes through apps/api:
// approvals, tickets and CSAT all have role rules or API-only tables.

ApiClient _api(Ref ref) => ref.read(apiProvider);

DateTime? _dt(Object? v) => v == null ? null : DateTime.tryParse('$v')?.toLocal();
double? _num(Object? v) => v is num ? v.toDouble() : null;

// ---- support tickets ----------------------------------------------------------

/// Customer-facing categories → the desk's category values.
const ticketCategories = <String, String>{
  'meta_channel': 'Meta / WhatsApp',
  'messaging': 'Inbox & messaging',
  'templates': 'Templates & campaigns',
  'ai': 'AI agents & credits',
  'billing': 'Billing & plan',
  'api_integration': 'API & integrations',
  'onboarding': 'Getting started',
  'account': 'Account & team',
  'other': 'Something else',
};

const ticketSeverities = <String, String>{
  'low': 'Low: a question',
  'normal': 'Normal: something is wrong',
  'high': 'High: a feature is not working',
  'critical': 'Critical: we cannot message customers',
};

/// QA-34: the ticket shows the level alone ("Low"), capitalised like every
/// other value on the sheet; the raw API value was "low".
String ticketSeverityLabel(String s) {
  final full = ticketSeverities[s];
  if (full != null) return full.split(':').first;
  return s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
}

String ticketStatusLabel(String s) => switch (s) {
      'open' => 'Open',
      'in_progress' => 'In progress',
      'waiting_customer' => 'Waiting for you',
      'escalated' => 'Escalated',
      'resolved' => 'Resolved',
      'closed' => 'Closed',
      _ => s,
    };

class Ticket {
  const Ticket({
    required this.number,
    required this.subject,
    required this.category,
    required this.severity,
    required this.status,
    this.description,
    this.resolution,
    this.requester,
    this.createdAt,
    this.firstResponseDueAt,
    this.resolutionDueAt,
    this.firstRespondedAt,
    this.resolvedAt,
  });
  final int number;
  final String subject;
  final String category;
  final String severity;
  final String status;
  final String? description;
  final String? resolution;
  final String? requester;
  final DateTime? createdAt;
  final DateTime? firstResponseDueAt;
  final DateTime? resolutionDueAt;
  final DateTime? firstRespondedAt;
  final DateTime? resolvedAt;

  bool get isOpen => status != 'resolved' && status != 'closed';

  factory Ticket.fromJson(Map<String, dynamic> j) => Ticket(
        number: (j['number'] as num).toInt(),
        subject: '${j['subject'] ?? ''}',
        category: '${j['category'] ?? 'other'}',
        severity: '${j['severity'] ?? 'normal'}',
        status: '${j['status'] ?? 'open'}',
        description: j['description'] as String?,
        resolution: j['resolution'] as String?,
        requester: j['requester'] as String?,
        createdAt: _dt(j['created_at']),
        firstResponseDueAt: _dt(j['first_response_due_at']),
        resolutionDueAt: _dt(j['resolution_due_at']),
        firstRespondedAt: _dt(j['first_responded_at']),
        resolvedAt: _dt(j['resolved_at']),
      );
}

class TicketEvent {
  const TicketEvent(
      {required this.kind, required this.by, this.body, this.toValue, this.at});
  final String kind;
  final String by;
  final String? body;
  final String? toValue;
  final DateTime? at;
  factory TicketEvent.fromJson(Map<String, dynamic> j) => TicketEvent(
        kind: '${j['kind']}',
        by: '${j['by'] ?? 'Support'}',
        body: j['body'] as String?,
        toValue: j['to_value'] as String?,
        at: _dt(j['created_at']),
      );
}

final ticketsProvider = FutureProvider.autoDispose<List<Ticket>>((ref) async {
  if (ref.watch(accountIdProvider) == null) return const [];
  final j = await _api(ref).request('GET', '/support/tickets') as Map<String, dynamic>;
  return (j['tickets'] as List)
      .map((e) => Ticket.fromJson(e as Map<String, dynamic>))
      .toList();
});

final ticketDetailProvider = FutureProvider.autoDispose
    .family<({Ticket ticket, List<TicketEvent> events}), int>((ref, n) async {
  ref.watch(accountIdProvider);
  final j = await _api(ref).request('GET', '/support/tickets/$n') as Map<String, dynamic>;
  return (
    ticket: Ticket.fromJson(j['ticket'] as Map<String, dynamic>),
    events: (j['events'] as List)
        .map((e) => TicketEvent.fromJson(e as Map<String, dynamic>))
        .toList(),
  );
});

Future<int> createTicket(
  ApiClient api, {
  required String subject,
  required String description,
  required String category,
  required String severity,
  required Map<String, String> context,
}) async {
  final j = await api.request('POST', '/support/tickets', body: {
    'subject': subject,
    'description': description,
    'category': category,
    'severity': severity,
    'source': 'mobile',
    'context': context,
  }) as Map<String, dynamic>;
  return (j['number'] as num).toInt();
}

Future<void> commentOnTicket(ApiClient api, int number, String body) =>
    api.request('POST', '/support/tickets/$number/comments', body: {'body': body});

// ---- campaign approval ------------------------------------------------------------

const approvalModes = <String, String>{
  'off': 'Off: campaigns send right away',
  'agents': 'Agents need approval',
  'everyone': 'Everyone needs approval (no self-approval)',
};

class CampaignPolicy {
  const CampaignPolicy(
    this.mode,
    this.approvalAbove,
    this.maxRecipients, {
    this.rateMinor = 0,
    this.rateIsDefault = true,
    this.currency = 'INR',
    this.maxSpendMinor,
  });
  final String mode;
  /// Migration 115: estimated cost per message, and the per-campaign
  /// ceiling on that estimate. Minor units.
  final int rateMinor;
  final bool rateIsDefault;
  final String currency;
  final int? maxSpendMinor;
  /// Above this many recipients, approval is required for every role.
  final int? approvalAbove;
  /// Hard ceiling per campaign.
  final int? maxRecipients;
}

final campaignPolicyProvider = FutureProvider.autoDispose<CampaignPolicy>((ref) async {
  ref.watch(accountIdProvider);
  final j = await _api(ref).request('GET', '/whatsapp/broadcast-approvals/policy')
      as Map<String, dynamic>;
  return CampaignPolicy(
    '${j['approval_mode'] ?? 'off'}',
    (j['approval_above_recipients'] as num?)?.toInt(),
    (j['max_recipients'] as num?)?.toInt(),
    rateMinor: (j['message_rate_minor'] as num?)?.toInt() ?? 0,
    rateIsDefault: j['message_rate_is_default'] != false,
    currency: (j['rate_currency'] as String?) ?? 'INR',
    maxSpendMinor: (j['max_spend_minor'] as num?)?.toInt(),
  );
});

/// Only the keys passed change; a limit passed as null is cleared.
Future<void> saveCampaignPolicy(ApiClient api, Map<String, Object?> changes) =>
    api.request('PUT', '/whatsapp/broadcast-approvals/policy', body: changes);

class PendingCampaign {
  const PendingCampaign({
    required this.id,
    required this.name,
    required this.template,
    required this.recipients,
    required this.submittedBy,
    required this.submittedById,
    this.scheduledAt,
    this.createdAt,
    this.objective,
    this.estimatedCostMinor,
    this.spendCapMinor,
    this.currency = 'INR',
    this.requestedApproverId,
  });
  final String id;
  final String name;
  final String template;
  /// Migration 115 — null on campaigns submitted before it.
  final String? objective;
  final int? estimatedCostMinor;
  final int? spendCapMinor;
  final String currency;
  final String? requestedApproverId;
  final int recipients;
  final String submittedBy;
  final String submittedById;
  final DateTime? scheduledAt;
  final DateTime? createdAt;
}

final pendingApprovalsProvider =
    FutureProvider.autoDispose<List<PendingCampaign>>((ref) async {
  if (ref.watch(accountIdProvider) == null) return const [];
  // An API read, so no realtime: re-read every 30 s while on screen (QA-25).
  final t = Timer(const Duration(seconds: 30), ref.invalidateSelf);
  ref.onDispose(t.cancel);
  final j = await _api(ref).request('GET', '/whatsapp/broadcast-approvals/pending')
      as Map<String, dynamic>;
  return [
    for (final e in (j['broadcasts'] as List).cast<Map<String, dynamic>>())
      PendingCampaign(
        id: e['id'] as String,
        name: '${e['name'] ?? 'Untitled'}',
        template: '${e['template_name'] ?? ''}',
        recipients: (e['total_recipients'] as num?)?.toInt() ?? 0,
        submittedBy: '${e['submitted_by_name'] ?? 'Teammate'}',
        submittedById: '${e['user_id'] ?? ''}',
        scheduledAt: _dt(e['scheduled_at']),
        createdAt: _dt(e['created_at']),
        objective: e['objective'] as String?,
        estimatedCostMinor: (e['estimated_cost_minor'] as num?)?.toInt(),
        spendCapMinor: (e['spend_cap_minor'] as num?)?.toInt(),
        currency: (e['cost_currency'] as String?) ?? 'INR',
        requestedApproverId: e['requested_approver_id'] as String?,
      ),
  ];
});

class ApprovalEvent {
  const ApprovalEvent(this.decision, this.actor, this.reason, this.at);
  final String decision;
  final String? actor;
  final String? reason;
  final DateTime? at;
}

final approvalHistoryProvider =
    FutureProvider.autoDispose.family<List<ApprovalEvent>, String>((ref, id) async {
  final j = await _api(ref).request('GET', '/whatsapp/broadcast-approvals/$id')
      as Map<String, dynamic>;
  return [
    for (final e in (j['events'] as List).cast<Map<String, dynamic>>())
      ApprovalEvent('${e['decision']}', e['actor_name'] as String?,
          e['reason'] as String?, _dt(e['created_at'])),
  ];
});

Future<String> approveCampaign(ApiClient api, String id) async {
  final j = await api.request('POST', '/whatsapp/broadcast-approvals/$id/approve')
      as Map<String, dynamic>;
  return '${j['status']}';
}

Future<void> rejectCampaign(ApiClient api, String id, String reason) => api.request(
    'POST', '/whatsapp/broadcast-approvals/$id/reject',
    body: {'reason': reason});

// ---- service metrics -----------------------------------------------------------------

class AgentPace {
  const AgentPace(this.userId, this.name, this.replies, this.medianMinutes);
  final String userId;
  final String name;
  final int replies;
  final double? medianMinutes;
}

class ResponseTimes {
  const ResponseTimes({
    required this.days,
    required this.targetMinutes,
    required this.turns,
    required this.answered,
    required this.waiting,
    required this.byBot,
    required this.medianMinutes,
    required this.avgMinutes,
    required this.withinTargetPct,
    required this.byAgent,
    required this.definition,
  });
  final int days;
  final int targetMinutes;
  final int turns;
  final int answered;
  final int waiting;
  final int byBot;
  final double? medianMinutes;
  final double? avgMinutes;
  final int? withinTargetPct;
  final List<AgentPace> byAgent;
  final String definition;
}

ResponseTimes _responseTimes(Map<String, dynamic> j, int days) => ResponseTimes(
      days: (j['window_days'] as num?)?.toInt() ?? days,
      targetMinutes: (j['target_minutes'] as num?)?.toInt() ?? 15,
      turns: (j['turns'] as num?)?.toInt() ?? 0,
      answered: (j['answered'] as num?)?.toInt() ?? 0,
      waiting: (j['waiting'] as num?)?.toInt() ?? 0,
      byBot: (j['answered_by_bot'] as num?)?.toInt() ?? 0,
      medianMinutes: _num(j['median_minutes']),
      avgMinutes: _num(j['avg_minutes']),
      withinTargetPct: (j['within_target_pct'] as num?)?.toInt(),
      byAgent: [
        for (final a
            in (j['by_agent'] as List? ?? []).cast<Map<String, dynamic>>())
          AgentPace('${a['user_id']}', '${a['name']}',
              (a['replies'] as num?)?.toInt() ?? 0, _num(a['median_minutes'])),
      ],
      definition: '${j['definition'] ?? ''}',
    );

/// The last [days] days up to now (Home).
final responseTimesProvider =
    FutureProvider.autoDispose.family<ResponseTimes, int>((ref, days) async {
  ref.watch(accountIdProvider);
  final j = await _api(ref).request('GET', '/insights/response-times?days=$days')
      as Map<String, dynamic>;
  return _responseTimes(j, days);
});

/// A calendar range, first and last day included (Analytics). C2-09: a
/// custom range used to be approximated by "the last N days".
typedef MetricsRange = ({DateTime first, DateTime last});

/// The range as the phone's own local midnights, so a range in IST is not
/// shifted by the server reading dates as UTC.
String metricsRangeQuery(MetricsRange r) {
  final since = DateTime(r.first.year, r.first.month, r.first.day);
  final until = DateTime(r.last.year, r.last.month, r.last.day + 1);
  String iso(DateTime t) => Uri.encodeQueryComponent(t.toUtc().toIso8601String());
  return 'since=${iso(since)}&until=${iso(until)}';
}

int metricsRangeDays(MetricsRange r) =>
    DateTime(r.last.year, r.last.month, r.last.day)
        .difference(DateTime(r.first.year, r.first.month, r.first.day))
        .inHours ~/
        24 +
    1;

final responseTimesForRangeProvider = FutureProvider.autoDispose
    .family<ResponseTimes, MetricsRange>((ref, r) async {
  ref.watch(accountIdProvider);
  final j = await _api(ref)
      .request('GET', '/insights/response-times?${metricsRangeQuery(r)}')
      as Map<String, dynamic>;
  return _responseTimes(j, metricsRangeDays(r));
});

class AgentCsat {
  const AgentCsat(this.userId, this.name, this.rated, this.csatPct);
  final String userId;
  final String name;
  final int rated;
  final int? csatPct;
}

class CsatSummary {
  const CsatSummary(this.days, this.requested, this.rated, this.avgScore,
      this.csatPct, this.byAgent, this.definition);
  final int days;
  final int requested;
  final int rated;
  final double? avgScore;
  final int? csatPct;
  final List<AgentCsat> byAgent;
  final String definition;
}

CsatSummary _csat(Map<String, dynamic> j, int days) => CsatSummary(
      (j['window_days'] as num?)?.toInt() ?? days,
      (j['requested'] as num?)?.toInt() ?? 0,
      (j['rated'] as num?)?.toInt() ?? 0,
      _num(j['avg_score']),
      (j['csat_pct'] as num?)?.toInt(),
      [
        for (final a
            in (j['by_agent'] as List? ?? []).cast<Map<String, dynamic>>())
          AgentCsat('${a['user_id']}', '${a['name']}',
              (a['rated'] as num?)?.toInt() ?? 0,
              (a['csat_pct'] as num?)?.toInt()),
      ],
      '${j['definition'] ?? ''}',
    );

final csatProvider =
    FutureProvider.autoDispose.family<CsatSummary, int>((ref, days) async {
  ref.watch(accountIdProvider);
  final j = await _api(ref).request('GET', '/insights/csat?days=$days')
      as Map<String, dynamic>;
  return _csat(j, days);
});

final csatForRangeProvider = FutureProvider.autoDispose
    .family<CsatSummary, MetricsRange>((ref, r) async {
  ref.watch(accountIdProvider);
  final j = await _api(ref)
      .request('GET', '/insights/csat?${metricsRangeQuery(r)}')
      as Map<String, dynamic>;
  return _csat(j, metricsRangeDays(r));
});

/// Latest rating request of one conversation: null = never asked.
final conversationCsatProvider = FutureProvider.autoDispose
    .family<({DateTime? requestedAt, int? score})?, String>((ref, id) async {
  final j = await _api(ref).request('GET', '/insights/csat/conversations/$id')
      as Map<String, dynamic>;
  final l = j['latest'];
  if (l is! Map) return null;
  return (
    requestedAt: _dt(l['requested_at']),
    score: (l['score'] as num?)?.toInt(),
  );
});

Future<void> requestCsat(ApiClient api, String conversationId) => api.request(
    'POST', '/insights/csat/request',
    body: {'conversation_id': conversationId});

/// Pure: "4 min", "1 h 20 min", "2 d 3 h".
String fmtMinutes(double? m) {
  // No replies to measure: 0, not "N/A" (product decision).
  if (m == null) return '0 min';
  if (m < 1) return '< 1 min';
  if (m < 60) return '${m.round()} min';
  final h = m / 60;
  if (h < 24) {
    final hh = h.floor();
    final mm = (m - hh * 60).round();
    return mm == 0 ? '$hh h' : '$hh h $mm min';
  }
  final d = (h / 24).floor();
  final rh = (h - d * 24).round();
  return rh == 0 ? '$d d' : '$d d $rh h';
}

// ---- availability ----------------------------------------------------------------------

const availabilityLabels = <String, String>{
  'online': 'Online',
  'away': 'Away',
  'busy': 'Busy',
  'offline': 'Offline',
};

final myAvailabilityProvider = FutureProvider.autoDispose<String>((ref) async {
  ref.watch(accountIdProvider);
  final j = await _api(ref).request('GET', '/insights/availability')
      as Map<String, dynamic>;
  return '${j['availability'] ?? 'online'}';
});

Future<void> setMyAvailability(ApiClient api, String value) =>
    api.request('PUT', '/insights/availability', body: {'availability': value});

// ---- AI draft ------------------------------------------------------------------------------

/// POST /ai/draft — a suggestion only; nothing is sent.
Future<String> aiDraft(ApiClient api, String conversationId) async {
  final j = await api.request('POST', '/ai/draft',
      body: {'conversation_id': conversationId});
  if (j is Map) {
    for (final k in const ['draft', 'text', 'reply', 'suggestion']) {
      final v = j[k];
      if (v is String && v.trim().isNotEmpty) return v.trim();
    }
  }
  throw ApiException(500, 'The AI returned no draft.');
}
