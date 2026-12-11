/// Pure rules for composing a broadcast on the phone (no Flutter, no network),
/// so they can be unit-tested.
library;

import 'models.dart' show glyphSafe;

/// A template the phone is allowed to send.
///
/// The phone covers the common case: body text with `{{1}}`-style variables.
/// Anything that needs per-send media, a location pin, or a button parameter
/// is left to the web editor, because a half-filled one is a rejected send.
class ComposeTemplate {
  const ComposeTemplate({
    required this.name,
    required this.language,
    required this.body,
    this.headerType,
    this.headerContent,
    this.buttons,
  });

  final String name;
  final String language;
  final String body;
  final String? headerType;
  final String? headerContent;
  final dynamic buttons;

  factory ComposeTemplate.fromJson(Map<String, dynamic> j) => ComposeTemplate(
    name: j['name'] as String,
    language: (j['language'] as String?) ?? 'en_US',
    // Display only: sends use the template NAME (QA-23).
    body: glyphSafe((j['body_text'] as String?) ?? ''),
    headerType: j['header_type'] as String?,
    headerContent: j['header_content'] as String?,
    buttons: j['buttons'],
  );

  /// Why the phone cannot send this template, or null when it can.
  String? get unsupportedReason {
    final h = (headerType ?? '').toUpperCase();
    if (h == 'IMAGE' || h == 'VIDEO' || h == 'DOCUMENT') {
      return 'Needs a header file. Send it from the web';
    }
    if (h == 'LOCATION') return 'Needs a location pin. Send it from the web';
    if (h == 'TEXT' && (headerContent ?? '').contains('{{')) {
      return 'Has a header variable. Send it from the web';
    }
    final b = buttons;
    if (b is List) {
      for (final x in b) {
        if (x is Map && '${x['url'] ?? ''}'.contains('{{')) {
          return 'Has a button variable. Send it from the web';
        }
      }
    }
    return null;
  }
}

final _varRe = RegExp(r'\{\{\s*(\d+)\s*\}\}');

/// Distinct placeholder numbers in the body, in numeric order ("2" before
/// "10", which a plain string sort gets wrong).
List<String> templateVariableKeys(String body) {
  final seen = <int>{};
  for (final m in _varRe.allMatches(body)) {
    seen.add(int.parse(m.group(1)!));
  }
  final sorted = seen.toList()..sort();
  return [for (final n in sorted) '$n'];
}

/// How one placeholder is filled for every recipient.
sealed class VarFill {
  const VarFill();
  Map<String, String> toJson();
}

/// The same text for everyone.
class StaticFill extends VarFill {
  const StaticFill(this.value);
  final String value;
  @override
  Map<String, String> toJson() => {'type': 'static', 'value': value};
}

/// A field of each contact: name | phone | email | company.
class FieldFill extends VarFill {
  const FieldFill(this.field);
  final String field;
  @override
  Map<String, String> toJson() => {'type': 'field', 'value': field};
}

enum AudienceKind { all, tags, segments }

class AudiencePick {
  const AudiencePick(this.kind, {this.ids = const []});
  final AudienceKind kind;
  final List<String> ids;

  /// False while the pick cannot mean anything (tags chosen, none selected).
  bool get isComplete => kind == AudienceKind.all || ids.isNotEmpty;

  Map<String, dynamic> toJson() => switch (kind) {
    AudienceKind.all => {'type': 'all'},
    AudienceKind.tags => {'type': 'tags', 'tagIds': ids},
    AudienceKind.segments => {'type': 'segments', 'segmentIds': ids},
  };
}

/// True when every placeholder has a non-empty fill.
bool variablesComplete(List<String> keys, Map<String, VarFill> fills) {
  for (final k in keys) {
    final f = fills[k];
    if (f == null) return false;
    if (f is StaticFill && f.value.trim().isEmpty) return false;
  }
  return true;
}

/// The API refuses anything under a minute away or past 90 days; saying so
/// on the phone first is kinder than a round trip to a 400.
const minScheduleLead = Duration(minutes: 1);
const maxScheduleAhead = Duration(days: 90);

/// Why [at] cannot be used as a send time, or null when it can.
String? scheduleError(DateTime at, DateTime now) {
  final lead = at.difference(now);
  if (lead < minScheduleLead) return 'Pick a time at least a minute from now.';
  if (lead > maxScheduleAhead) {
    return 'Campaigns can be scheduled up to 90 days ahead.';
  }
  return null;
}

/// The request body for `POST /whatsapp/broadcasts`. [scheduledAt] null =
/// send now; otherwise it is sent as an absolute (UTC) instant, so the
/// phone's time zone cannot change when it goes out.
Map<String, dynamic> buildBroadcastBody({
  required String name,
  required ComposeTemplate template,
  required AudiencePick audience,
  required Map<String, VarFill> fills,
  DateTime? scheduledAt,
  Objective? objective,
  int? spendCapMinor,
  String? approverId,
}) {
  final keys = templateVariableKeys(template.body);
  return {
    'name': name.trim(),
    'template_name': template.name,
    'template_language': template.language,
    'audience': audience.toJson(),
    'variables': {for (final k in keys) k: fills[k]!.toJson()},
    if (scheduledAt != null) 'scheduled_at': scheduledAt.toUtc().toIso8601String(),
    if (objective != null) 'objective': objective.wire,
    'spend_cap_minor': ?spendCapMinor,
    'approver_id': ?approverId,
  };
}

/// Step 1 of the wizard (C02). Wire values match migration 115's CHECK.
enum Objective {
  promotion('promotion', 'Promotion', 'Offer, sale or new product'),
  announcement('announcement', 'Announcement', 'News or an update'),
  reminder('reminder', 'Reminder', 'Appointment, payment or event'),
  reEngagement('re_engagement', 'Re-engagement', 'Win back quiet customers'),
  other('other', 'Other', 'Anything else');

  const Objective(this.wire, this.label, this.hint);
  final String wire, label, hint;

  static Objective? fromWire(String? w) {
    for (final o in values) {
      if (o.wire == w) return o;
    }
    return null;
  }
}

/// "1,500" or "1500.50" → minor units (150050). null when empty; throws
/// [FormatException] on anything else, so the field can say what is wrong.
int? parseMoneyToMinor(String raw) {
  final t = raw.replaceAll(',', '').trim();
  if (t.isEmpty) return null;
  // C2-12: a well-formed but huge amount is a size problem, not a format
  // one — "Enter an amount like 1500" for 99999999999 told people to type
  // what they had typed.
  if (RegExp(r'^\d{11,}(\.\d{1,2})?$').hasMatch(t)) {
    throw const FormatException('That is too large. The cap can be at most 9999999999.99');
  }
  if (!RegExp(r'^\d{1,10}(\.\d{1,2})?$').hasMatch(t)) {
    throw const FormatException('Enter an amount like 1500 or 1500.50');
  }
  final parts = t.split('.');
  final whole = int.parse(parts[0]);
  final frac = parts.length > 1 ? int.parse(parts[1].padRight(2, '0')) : 0;
  final minor = whole * 100 + frac;
  if (minor < 1) throw const FormatException('The cap must be more than zero');
  return minor;
}

/// A Meta phone-number id of nothing but zeros is a placeholder, not a
/// number anything can send from (C2-15).
bool isPlaceholderId(String? id) =>
    id != null && RegExp(r'^0+$').hasMatch(id.trim());

String formatMinor(int minor, String currency) {
  final symbol = currency == 'INR' ? '₹' : '$currency ';
  final whole = minor ~/ 100;
  final frac = (minor % 100).toString().padLeft(2, '0');
  final grouped = whole.toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => ',',
  );
  return '$symbol$grouped.$frac';
}

/// POST /whatsapp/broadcasts/preflight — the server's own count and
/// estimate, so what the wizard shows is what will be charged.
class Preflight {
  const Preflight({
    required this.matched,
    required this.excludedNoPhone,
    required this.excludedOptedOut,
    required this.duplicatesRemoved,
    required this.eligible,
    required this.rateMinor,
    required this.currency,
    required this.estimatedCostMinor,
    this.spendRefusal,
    this.maxRecipients,
    this.overMaxRecipients = false,
    this.needsApproval = false,
    this.templateProblem,
    this.senderPhoneId,
    this.senderStatus,
    this.senderQuality,
    this.senderTier,
  });

  final int matched, excludedNoPhone, excludedOptedOut, duplicatesRemoved;
  final int eligible, rateMinor, estimatedCostMinor;
  final String currency;
  final String? spendRefusal, templateProblem;
  final int? maxRecipients;
  final bool overMaxRecipients, needsApproval;
  final String? senderPhoneId, senderStatus, senderQuality, senderTier;

  bool get hasSender => senderPhoneId != null;

  /// Everything that would make the server refuse the submission.
  List<String> get blockers => [
    if (!hasSender) 'WhatsApp is not connected for this workspace.',
    if (eligible == 0) 'Nobody in this audience can receive the message.',
    if (overMaxRecipients)
      'Above your workspace limit of $maxRecipients recipients per campaign.',
    ?templateProblem,
    ?spendRefusal,
  ];

  static int _i(Object? v) => v is num ? v.toInt() : 0;

  factory Preflight.fromJson(Map<String, dynamic> j) {
    final s = j['sender'];
    final sender = s is Map ? s : const {};
    return Preflight(
      matched: _i(j['matched']),
      excludedNoPhone: _i(j['excluded_no_phone']),
      excludedOptedOut: _i(j['excluded_opted_out']),
      duplicatesRemoved: _i(j['duplicates_removed']),
      eligible: _i(j['eligible']),
      rateMinor: _i(j['rate_minor']),
      currency: (j['currency'] as String?) ?? 'INR',
      estimatedCostMinor: _i(j['estimated_cost_minor']),
      spendRefusal: j['spend_refusal'] as String?,
      maxRecipients: (j['max_recipients'] as num?)?.toInt(),
      overMaxRecipients: j['over_max_recipients'] == true,
      needsApproval: j['needs_approval'] == true,
      templateProblem: j['template_problem'] as String?,
      senderPhoneId: sender['phone_number_id'] as String?,
      senderStatus: sender['status'] as String?,
      senderQuality: sender['quality_rating'] as String?,
      senderTier: sender['messaging_limit_tier'] as String?,
    );
  }
}

class Approver {
  const Approver(this.userId, this.name, this.role);
  final String userId, name, role;
  factory Approver.fromJson(Map<String, dynamic> j) => Approver(
    j['user_id'] as String,
    (j['name'] as String?) ?? 'Teammate',
    (j['role'] as String?) ?? '',
  );
}

/// The template body with each placeholder replaced by a readable stand-in,
/// for the review step.
String previewBody(String body, Map<String, VarFill> fills) {
  return body.replaceAllMapped(_varRe, (m) {
    final f = fills[m.group(1)!];
    return switch (f) {
      StaticFill(:final value) when value.trim().isNotEmpty => value,
      FieldFill(:final field) => '[$field]',
      _ => m.group(0)!,
    };
  });
}

/// Why a live-filter segment cannot match anybody as it is stored, or null
/// when its rules are usable (C2-02).
///
/// A MIRROR of migration 076: `segment_complete_rules()` drops a rule with
/// no field, no `op` or no value, and `contact_matches_segment_rule()`
/// answers FALSE for a tag rule whose value is not a tag id. Both are
/// deliberate (an unreadable rule must never mean "everyone"), and both are
/// silent: the picker showed "Matched contacts 0" with nothing saying why.
/// Seen on two segments saved with `operator` instead of `op` and a tag
/// NAME instead of its id. Change this only together with the SQL.
String? segmentFilterProblem(Object? filter) {
  const fix = 'Edit its rules on the web (Contacts > Segments).';
  final rules = filter is Map ? filter['rules'] : null;
  if (rules is! List || rules.isEmpty) {
    return 'This live filter has no rules, so it matches nobody. $fix';
  }
  final all = !(filter is Map && filter['match'] == 'any');
  var usable = 0;
  var tagByName = false;
  for (final r in rules) {
    if (r is! Map) continue;
    final field = '${r['field'] ?? ''}';
    final op = '${r['op'] ?? ''}';
    final value = '${r['value'] ?? ''}';
    final complete = field.isNotEmpty &&
        op.isNotEmpty &&
        (op == 'is_set' || op == 'is_not_set' || value.isNotEmpty);
    if (!complete) continue;
    if (field == 'tag' && !_uuid.hasMatch(value)) {
      tagByName = true;
      continue;
    }
    usable++;
  }
  if (usable == 0 && !tagByName) {
    return "This live filter's rules can't be read, so it matches nobody. $fix";
  }
  if (tagByName && (all || usable == 0)) {
    return 'This live filter names a tag the filter cannot read, so it matches nobody. $fix';
  }
  return null;
}

final _uuid = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);
