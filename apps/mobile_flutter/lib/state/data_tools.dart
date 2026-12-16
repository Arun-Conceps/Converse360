import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models.dart' show glyphSafe;
import 'auth.dart';
import 'data.dart';

/// One line in a read-only workspace list (segment, automation, flow, agent).
///
/// QA-23 (1.6.4 retest): every one of these names was typed by somebody, so
/// it is made safe to draw HERE, once, for all four lists. The Audience tab
/// read segment names through this class and still drew "Hot leads — all
/// channels" with a bar after the campaign wizard (which builds its own
/// [AudienceOption]) had been fixed.
class ToolRow {
  ToolRow({
    required this.id,
    required this.kind,
    required String title,
    required String subtitle,
    this.badge,
    this.active,
    this.meta,
    String? description,
    this.facts = const [],
  }) : title = glyphSafe(title),
       subtitle = glyphSafe(subtitle),
       description = description == null || description.trim().isEmpty
           ? null
           : glyphSafe(description.trim());
  final String id;

  /// 'segment' | 'automation' | 'flow' | 'agent'.
  final String kind;
  final String title;
  final String subtitle;
  final String? badge;

  /// null = the thing has no on/off state.
  final bool? active;
  final String? meta;

  /// Shown on the details sheet only.
  final String? description;
  final List<(String, String)> facts;

  /// Where this is edited on the web dashboard (editing stays there).
  String get webPath => switch (kind) {
    'automation' => '/automations/$id',
    'flow' => '/flows/$id',
    'agent' => '/agents/$id',
    _ => '/contacts',
  };
}

String _when(Object? iso) {
  final t = DateTime.tryParse('${iso ?? ''}')?.toLocal();
  if (t == null) return 'Never';
  const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep',
      'Oct', 'Nov', 'Dec'];
  final hh = t.hour % 12 == 0 ? 12 : t.hour % 12;
  final mm = t.minute.toString().padLeft(2, '0');
  return '${t.day} ${m[t.month - 1]} ${t.year}, $hh:$mm ${t.hour < 12 ? 'AM' : 'PM'}';
}

String _channels(List<String> ch) => ch.isEmpty
    ? 'Any channel'
    : ch.map((c) => c.isEmpty ? c : '${c[0].toUpperCase()}${c.substring(1)}').join(', ');

/// How many people are in a segment, through the ONE correct resolver
/// (`resolve_segment_contact_ids`, migration 076): reading the member table
/// directly returns nothing for a dynamic segment.
final segmentSizeProvider =
    FutureProvider.autoDispose.family<int, String>((ref, id) async {
  final r = await sb.rpc('resolve_segment_contact_ids', params: {'p_segment_id': id});
  return r is List ? r.length : 0;
});

String _pretty(String? s) => (s ?? '').replaceAll('_', ' ').trim().isEmpty
    ? ''
    : '${s![0].toUpperCase()}${s.substring(1).replaceAll('_', ' ')}';

// Same rule as the rest of the app: RLS scopes to MEMBERSHIPS, so every query
// names the active workspace itself.

final segmentsProvider = FutureProvider.autoDispose<List<ToolRow>>((ref) async {
  final accountId = ref.watch(accountIdProvider);
  if (accountId == null) return const [];
  final rows = await sb
      .from('contact_segments')
      .select('id, name, description, kind, created_at, updated_at')
      .eq('account_id', accountId)
      .order('created_at', ascending: false);
  return rows
      .map(
        (r) => ToolRow(
          id: '${r['id']}',
          kind: 'segment',
          description: r['description'] as String?,
          facts: [
            ('Type', r['kind'] == 'dynamic' ? 'Saved filter (updates itself)' : 'Fixed list'),
            ('Created', _when(r['created_at'])),
            ('Last changed', _when(r['updated_at'])),
          ],
          title: r['name'] as String,
          subtitle: (r['description'] as String?)?.trim().isNotEmpty == true
              ? r['description'] as String
              : (r['kind'] == 'dynamic'
                    ? 'Saved filter, updates itself'
                    : 'Fixed list of contacts'),
          badge: _pretty(r['kind'] as String?),
        ),
      )
      .toList();
});

final automationsProvider = FutureProvider.autoDispose<List<ToolRow>>((
  ref,
) async {
  final accountId = ref.watch(accountIdProvider);
  if (accountId == null) return const [];
  final rows = await sb
      .from('automations')
      .select(
        'id, name, description, trigger_type, is_active, execution_count, '
        'channels, last_executed_at, created_at',
      )
      .eq('account_id', accountId)
      .order('created_at', ascending: false);
  return rows.map((r) {
    final ch = (r['channels'] as List?)?.cast<String>() ?? const [];
    return ToolRow(
      id: '${r['id']}',
      kind: 'automation',
      description: r['description'] as String?,
      facts: [
        ('Starts when', _pretty(r['trigger_type'] as String?)),
        ('Channels', _channels(ch)),
        ('Runs', '${r['execution_count'] ?? 0}'),
        ('Last run', _when(r['last_executed_at'])),
        ('Created', _when(r['created_at'])),
      ],
      title: r['name'] as String,
      subtitle:
          'When: ${_pretty(r['trigger_type'] as String?).toLowerCase()}${ch.isEmpty ? '' : '  ·  ${ch.join(', ')}'}',
      active: r['is_active'] as bool? ?? false,
      meta: '${r['execution_count'] ?? 0} runs',
    );
  }).toList();
});

final flowsProvider = FutureProvider.autoDispose<List<ToolRow>>((ref) async {
  final accountId = ref.watch(accountIdProvider);
  if (accountId == null) return const [];
  final rows = await sb
      .from('flows')
      .select(
        'id, name, description, status, trigger_type, execution_count, '
        'last_executed_at, created_at',
      )
      .eq('account_id', accountId)
      .order('created_at', ascending: false);
  return rows.map((r) {
    final status = r['status'] as String? ?? 'draft';
    return ToolRow(
      id: '${r['id']}',
      kind: 'flow',
      description: r['description'] as String?,
      facts: [
        ('Status', _pretty(status)),
        ('Starts on', _pretty(r['trigger_type'] as String?)),
        ('Channel', 'WhatsApp'),
        ('Runs', '${r['execution_count'] ?? 0}'),
        ('Last run', _when(r['last_executed_at'])),
      ],
      title: r['name'] as String,
      subtitle: (r['description'] as String?)?.trim().isNotEmpty == true
          ? r['description'] as String
          : 'Starts on: ${_pretty(r['trigger_type'] as String?).toLowerCase()}',
      badge: _pretty(status),
      active: status == 'active' || status == 'published',
      meta: '${r['execution_count'] ?? 0} runs',
    );
  }).toList();
});

final aiAgentsProvider = FutureProvider.autoDispose<List<ToolRow>>((ref) async {
  final accountId = ref.watch(accountIdProvider);
  if (accountId == null) return const [];
  final rows = await sb
      .from('ai_agents')
      .select(
        'id, name, channels, priority, is_active, auto_reply_enabled, '
        'test_mode, model, tone, handoff_enabled, business_description',
      )
      .eq('account_id', accountId)
      .order('priority');
  return rows.map((r) {
    final ch = (r['channels'] as List?)?.cast<String>() ?? const [];
    final mode = r['test_mode'] == true
        ? 'Test mode'
        : r['auto_reply_enabled'] == true
        ? 'Auto-replies'
        : 'Drafts only';
    return ToolRow(
      id: '${r['id']}',
      kind: 'agent',
      description: r['business_description'] as String?,
      facts: [
        ('Mode', mode),
        ('Channels', _channels(ch)),
        ('Routing priority', '${r['priority']}'),
        ('Model', (r['model'] as String?) ?? 'Workspace default'),
        ('Tone', _pretty(r['tone'] as String?)),
        ('Hand off to a human', r['handoff_enabled'] == true ? 'On' : 'Off'),
      ],
      title: r['name'] as String,
      subtitle: '$mode  ·  ${ch.isEmpty ? 'any channel' : ch.join(', ')}',
      active: r['is_active'] as bool? ?? false,
      meta: 'Priority ${r['priority']}',
    );
  }).toList();
});
