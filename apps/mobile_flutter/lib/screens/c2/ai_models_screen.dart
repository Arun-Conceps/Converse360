import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme.dart';
import '../../state/auth.dart';
import '../../ui/c2.dart';
import '../../ui/widgets.dart';

/// GET /ai/catalog: the Converse 01–06 personas. The server never sends the
/// backing provider or model, so neither does this screen.
class AiModel {
  const AiModel({
    required this.alias,
    required this.label,
    required this.name,
    required this.tagline,
    required this.status,
    required this.toolPolicy,
    this.description,
  });
  final String alias, label, name, tagline, status, toolPolicy;
  final String? description;

  factory AiModel.fromJson(Map<String, dynamic> j) => AiModel(
        alias: j['alias'] as String,
        label: (j['label'] as String?) ?? j['alias'] as String,
        name: (j['name'] as String?) ?? '',
        tagline: (j['tagline'] as String?) ?? '',
        description: j['description'] as String?,
        status: (j['status'] as String?) ?? 'coming_soon',
        toolPolicy: (j['tool_policy'] as String?) ?? 'none',
      );
}

String aiStatusLabel(String s) => switch (s) {
      'available' => 'Included',
      'upgrade' => 'Upgrade',
      _ => 'Coming soon',
    };

String toolPolicyLabel(String p) => switch (p) {
      'permissioned' => 'Can take actions you allow',
      'read_only' => 'Can look things up',
      _ => 'Answers only',
    };

class AiCatalog {
  const AiCatalog(this.models, this.note);
  final List<AiModel> models;
  final String? note;
}

final aiCatalogProvider = FutureProvider.autoDispose<AiCatalog>((ref) async {
  final accountId = ref.watch(accountIdProvider);
  if (accountId == null) return const AiCatalog([], null);
  final res = await ref.read(apiProvider).request('GET', '/ai/catalog')
      as Map<String, dynamic>;
  return AiCatalog([
    for (final m in (res['models'] as List? ?? const []))
      AiModel.fromJson(m as Map<String, dynamic>)
  ], res['runtime_note'] as String?);
});

class AiModelsScreen extends ConsumerWidget {
  const AiModelsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cat = ref.watch(aiCatalogProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Converse AI models')),
      body: TabPage(
        onRefresh: () async {
          ref.invalidate(aiCatalogProvider);
          await ref.read(aiCatalogProvider.future);
        },
        children: [
          AsyncSection(
            cat,
            onRetry: () => ref.invalidate(aiCatalogProvider),
            data: (c) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [
                if (c.models.isEmpty)
                  const EmptyState('The model catalogue is not published yet'),
                for (final m in c.models)
                  Semantics(
                    label: '${m.label} ${m.name}, ${aiStatusLabel(m.status)}',
                    child: SoftCard(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(children: [
                              Expanded(
                                child: Text.rich(TextSpan(children: [
                                  TextSpan(
                                      text: '${m.label}  ',
                                      style: TextStyle(
                                          color: C.muted,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700)),
                                  TextSpan(
                                      text: m.name,
                                      style: const TextStyle(
                                          fontSize: 18,
                                          fontWeight: FontWeight.w800)),
                                ])),
                              ),
                              Pill(aiStatusLabel(m.status),
                                  tone: m.status == 'available'
                                      ? PillTone.ok
                                      : m.status == 'upgrade'
                                          ? PillTone.warn
                                          : PillTone.plain),
                            ]),
                            const SizedBox(height: 4),
                            Text(m.tagline,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w600)),
                            if (m.description != null) ...[
                              const SizedBox(height: 4),
                              Text(m.description!,
                                  style:
                                      TextStyle(color: C.muted, fontSize: 13)),
                            ],
                            const SizedBox(height: 6),
                            Text(toolPolicyLabel(m.toolPolicy),
                                style:
                                    TextStyle(color: C.muted, fontSize: 12)),
                          ]),
                    ),
                  ),
                if (c.note != null) Callout(c.note!),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
