import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/theme.dart';
import '../state/access.dart';
import '../state/auth.dart';
import '../state/profile.dart';
import '../ui/brand.dart';
import 'profile_sheet.dart';

/// Top-left of Home: the person's photo (tap to edit profile), a greeting
/// with their role, and their first name — the header style of the BGR app.
class RoleHeader extends ConsumerWidget {
  const RoleHeader({super.key, required this.greeting});
  final String greeting;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final view = ref.watch(roleViewProvider);
    final p = ref.watch(myProfileProvider).value;
    final name =
        p?.firstName ?? (ref.watch(authProvider).email ?? '').split('@').first;
    return Semantics(
      button: true,
      label: '$greeting, $name, ${view.label}. Edit profile',
      child: InkWell(
        borderRadius: BorderRadius.circular(40),
        onTap: () => context.push('/profile'),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 12,
            children: [
              const ProfileAvatar(size: 50),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '$greeting · ${view.label}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        color: C.muted,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 19,
                        color: C.fg,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// White pill carrying the Converse360 wordmark (top-right of Home).
class LogoPill extends StatelessWidget {
  const LogoPill({super.key});
  @override
  Widget build(BuildContext context) => Container(
    height: 46,
    padding: const EdgeInsets.symmetric(horizontal: 12),
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: const Color(0xFFE4E8EE)),
    ),
    child: const BrandWordmark(width: 96),
  );
}

Future<void> showRolePicker(BuildContext context, WidgetRef ref) async {
  final current = ref.read(roleViewProvider);
  final views = currentAccess(ref).views;
  final chosen = await showModalBottomSheet<RoleView>(
    context: context,
    showDragHandle: true,
    builder: (c) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Switch workspace view',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
              ),
            ),
          ),
          for (final v in views)
            ListTile(
              leading: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: C.accentSoft,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(v.icon, color: C.accent),
              ),
              title: Text(
                v.label,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Text(v.blurb),
              trailing: v == current
                  ? const Icon(Icons.check_circle, color: C.accent)
                  : null,
              onTap: () => Navigator.pop(c, v),
            ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
  if (chosen == null || chosen == current) return;
  await ref.read(chosenViewProvider.notifier).set(chosen);
  if (context.mounted) context.go('/home');
}
