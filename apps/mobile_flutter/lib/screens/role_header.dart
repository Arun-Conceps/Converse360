import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/theme.dart';
import '../state/access.dart';
import '../state/auth.dart';
import '../ui/brand.dart';

/// Top-left of Home: the Converse360 logo, the role view on screen and the
/// workspace. Tapping it switches role view — and offers only the views this
/// person is authorised for (handoff section 3). With one view there is
/// nothing to switch, so there is no chevron and no sheet.
class RoleHeader extends ConsumerWidget {
  const RoleHeader({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authProvider);
    final view = ref.watch(roleViewProvider);
    final views = currentAccess(ref).views;
    final canSwitch = views.length > 1;

    return Semantics(
      button: canSwitch,
      label: 'Converse360, ${view.label} workspace${canSwitch ? ', switch role' : ''}',
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: canSwitch ? () => showRolePicker(context, ref) : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(mainAxisSize: MainAxisSize.min, spacing: 10, children: [
            const BrandMark(size: 34),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    Flexible(
                      child: Text(view.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 17, fontWeight: FontWeight.w800)),
                    ),
                    if (canSwitch)
                      const Icon(Icons.expand_more, size: 20, color: C.muted),
                  ]),
                  if (auth.workspace != null)
                    Text(auth.workspace!.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 12,
                            color: C.muted,
                            fontWeight: FontWeight.w400)),
                ],
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

Future<void> showRolePicker(BuildContext context, WidgetRef ref) async {
  final current = ref.read(roleViewProvider);
  final views = currentAccess(ref).views;
  final chosen = await showModalBottomSheet<RoleView>(
    context: context,
    showDragHandle: true,
    builder: (c) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text('Switch workspace view',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
          ),
        ),
        for (final v in views)
          ListTile(
            leading: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                  color: C.accentSoft, borderRadius: BorderRadius.circular(12)),
              child: Icon(v.icon, color: C.accent),
            ),
            title: Text(v.label, style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(v.blurb),
            trailing: v == current ? const Icon(Icons.check_circle, color: C.accent) : null,
            onTap: () => Navigator.pop(c, v),
          ),
        const SizedBox(height: 8),
      ]),
    ),
  );
  if (chosen == null || chosen == current) return;
  await ref.read(chosenViewProvider.notifier).set(chosen);
  if (context.mounted) context.go('/home');
}
