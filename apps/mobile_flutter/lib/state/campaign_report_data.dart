import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/api.dart';
import '../core/models_more.dart';
import 'data.dart' show sb;

/// Everything the single-campaign PDF shows beyond the [Broadcast] list row:
/// the rest of the broadcast row, who it went to, and its approval trail.
///
/// ⚠️ Workspace scoping: the broadcast row is filtered by `account_id`
/// itself; recipients inherit it through `broadcast_id` (a workspace-scoped
/// parent); tag/segment names are filtered by `account_id`. The approval
/// trail comes from the API (`broadcast_approvals` has no browser policy).

class ReportRecipient {
  const ReportRecipient({
    required this.name,
    required this.phone,
    required this.status,
    this.sentAt,
    this.deliveredAt,
    this.readAt,
    this.repliedAt,
    this.error,
  });
  final String? name;
  final String? phone;
  final String status;
  final DateTime? sentAt, deliveredAt, readAt, repliedAt;
  final String? error;

  /// The person, by name; their number when the contact has no name.
  String get label {
    final n = name?.trim() ?? '';
    if (n.isNotEmpty) return n;
    final p = phone?.trim() ?? '';
    return p.isNotEmpty ? p : 'Deleted contact';
  }
}

class ReportApproval {
  const ReportApproval(this.decision, this.actor, this.reason, this.at);
  final String decision;
  final String? actor;
  final String? reason;
  final DateTime? at;
}

class CampaignReportData {
  const CampaignReportData({
    this.workspace,
    this.objective,
    this.templateLanguage,
    this.templateCategory,
    this.sendingNumber,
    this.audience,
    this.createdBy,
    this.lastUpdate,
    this.estimatedCostMinor,
    this.costCurrency,
    this.recipients = const [],
    this.recipientCount = 0,
    this.approvals = const [],
  });
  final String? workspace;
  final String? objective;
  final String? templateLanguage;
  final String? templateCategory;
  final String? sendingNumber;

  /// "Everyone", "Tags: VIP, Leads", "Segments: … · excluding …".
  final String? audience;
  final String? createdBy;

  /// `broadcasts.updated_at`: there is no sent/completed column, so for a
  /// finished campaign this is the closest record of when it finished.
  final DateTime? lastUpdate;
  final int? estimatedCostMinor;
  final String? costCurrency;

  /// At most [recipientLimit] rows; [recipientCount] is the true total.
  final List<ReportRecipient> recipients;
  final int recipientCount;
  final List<ReportApproval> approvals;

  bool get truncated => recipientCount > recipients.length;
}

const recipientLimit = 1000;

DateTime? _dt(Object? v) => v is String ? DateTime.tryParse(v) : null;
int? _int(Object? v) =>
    v is int ? v : v is num ? v.toInt() : v is String ? int.tryParse(v) : null;

/// Loads the report data. Each part fails on its own: a missing approval
/// trail or sending number must not cost the user the whole PDF.
Future<CampaignReportData> loadCampaignReportData({
  required ApiClient api,
  required String accountId,
  required Broadcast b,
  String? workspace,
  Future<String?>? sendingNumber,
}) async {
  Future<T?> soft<T>(Future<T> f) async {
    try {
      return await f.timeout(const Duration(seconds: 15));
    } catch (_) {
      return null;
    }
  }

  final rowF = soft(sb
      .from('broadcasts')
      .select('objective, template_language, audience_filter, '
          'estimated_cost_minor, cost_currency, user_id, updated_at')
      .eq('id', b.id)
      .eq('account_id', accountId)
      .maybeSingle());
  final recipientsF = sb
      .from('broadcast_recipients')
      .select('status, sent_at, delivered_at, read_at, replied_at, '
          'error_message, contacts(name, phone)')
      .eq('broadcast_id', b.id)
      .order('created_at')
      .limit(recipientLimit);
  final countF = soft(sb
      .from('broadcast_recipients')
      .count(CountOption.exact)
      .eq('broadcast_id', b.id));
  final approvalsF = soft(
      api.request('GET', '/whatsapp/broadcast-approvals/${b.id}'));
  final categoryF = soft(sb
      .from('message_templates')
      .select('category')
      .eq('account_id', accountId)
      .eq('name', b.templateName)
      .limit(1));
  final numberF = sendingNumber
      ?.timeout(const Duration(seconds: 8))
      .then<String?>((v) => v, onError: (_) => null);

  final row = await rowF;
  // Recipients are the point of the report: a failure here fails the PDF
  // (and the caller shows "Could not create the PDF.").
  final recipientRows = await recipientsF.timeout(const Duration(seconds: 20));
  final count = await countF;
  final approvalsJ = await approvalsF;
  final categoryRows = await categoryF;

  final recipients = [
    for (final r in recipientRows)
      ReportRecipient(
        name: (r['contacts'] as Map?)?['name'] as String?,
        phone: (r['contacts'] as Map?)?['phone'] as String?,
        status: (r['status'] as String?) ?? 'pending',
        sentAt: _dt(r['sent_at']),
        deliveredAt: _dt(r['delivered_at']),
        readAt: _dt(r['read_at']),
        repliedAt: _dt(r['replied_at']),
        error: r['error_message'] as String?,
      ),
  ];

  final approvals = <ReportApproval>[];
  if (approvalsJ is Map && approvalsJ['events'] is List) {
    for (final e in (approvalsJ['events'] as List).whereType<Map>()) {
      approvals.add(ReportApproval('${e['decision']}',
          e['actor_name'] as String?, e['reason'] as String?, _dt(e['created_at'])));
    }
  }

  String? createdBy;
  final userId = row?['user_id'] as String?;
  if (userId != null) {
    final p = await soft(sb
        .from('profiles')
        .select('full_name, email')
        .eq('user_id', userId)
        .maybeSingle());
    final n = (p?['full_name'] as String?)?.trim();
    createdBy = (n != null && n.isNotEmpty) ? n : p?['email'] as String?;
  }

  final audience = await _describeAudience(row?['audience_filter'], accountId, soft);

  String? category;
  if (categoryRows != null && categoryRows.isNotEmpty) {
    category = categoryRows.first['category'] as String?;
  }

  return CampaignReportData(
    workspace: workspace,
    objective: row?['objective'] as String?,
    templateLanguage: row?['template_language'] as String?,
    templateCategory: category,
    sendingNumber: numberF == null ? null : await numberF,
    audience: audience,
    createdBy: createdBy,
    lastUpdate: _dt(row?['updated_at']),
    estimatedCostMinor: _int(row?['estimated_cost_minor']),
    costCurrency: row?['cost_currency'] as String?,
    recipients: recipients,
    recipientCount:
        count is int && count > recipients.length ? count : recipients.length,
    approvals: approvals,
  );
}

/// Turns `broadcasts.audience_filter` into words, looking up tag and
/// segment names in this workspace. An id whose tag was deleted is counted
/// rather than shown as a raw uuid.
Future<String?> _describeAudience(
  Object? filter,
  String accountId,
  Future<T?> Function<T>(Future<T>) soft,
) async {
  if (filter is! Map) return null;
  List<String> ids(Object? v) =>
      v is List ? v.whereType<String>().toList() : const [];

  final tagIds = {...ids(filter['tagIds']), ...ids(filter['excludeTagIds'])};
  final segIds = {
    ...ids(filter['segmentIds']),
    ...ids(filter['excludeSegmentIds'])
  };
  final names = <String, String>{};
  if (tagIds.isNotEmpty) {
    final rows = await soft(sb
        .from('tags')
        .select('id, name')
        .eq('account_id', accountId)
        .inFilter('id', tagIds.toList()));
    for (final r in rows ?? const <Map<String, dynamic>>[]) {
      names['${r['id']}'] = '${r['name']}';
    }
  }
  if (segIds.isNotEmpty) {
    final rows = await soft(sb
        .from('contact_segments')
        .select('id, name')
        .eq('account_id', accountId)
        .inFilter('id', segIds.toList()));
    for (final r in rows ?? const <Map<String, dynamic>>[]) {
      names['${r['id']}'] = '${r['name']}';
    }
  }
  String list(List<String> xs, String noun) {
    final known = [for (final x in xs) if (names[x] != null) names[x]!];
    final missing = xs.length - known.length;
    return [
      ...known,
      if (missing > 0) '$missing deleted $noun${missing == 1 ? '' : 's'}',
    ].join(', ');
  }

  final type = filter['type'] as String?;
  final base = switch (type) {
    'all' => 'Everyone in the workspace',
    'tags' => 'Tags: ${list(ids(filter['tagIds']), 'tag')}',
    'segments' => 'Segments: ${list(ids(filter['segmentIds']), 'segment')}',
    'custom_field' => 'Contacts matching a custom field',
    'csv' => 'Imported list of ${_int(filter['csvCount']) ?? 0} numbers',
    'contacts' =>
      'Hand-picked contacts (${_int(filter['contactCount']) ?? 0})',
    _ => type,
  };
  final exclusions = [
    if (ids(filter['excludeTagIds']).isNotEmpty)
      'tags ${list(ids(filter['excludeTagIds']), 'tag')}',
    if (ids(filter['excludeSegmentIds']).isNotEmpty)
      'segments ${list(ids(filter['excludeSegmentIds']), 'segment')}',
  ];
  if (base == null) return null;
  return exclusions.isEmpty ? base : '$base · excluding ${exclusions.join('; ')}';
}
