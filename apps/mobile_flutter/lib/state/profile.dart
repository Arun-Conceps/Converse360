import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'auth.dart';

/// The signed-in PERSON (`profiles` is one row per person since 096: one
/// name and one avatar across every workspace).
class MyProfile {
  const MyProfile({required this.name, required this.email, this.avatarUrl});
  final String name;
  final String email;
  final String? avatarUrl;

  /// First name for greetings; the email's local part when no name is set.
  String get firstName {
    final n = name.trim();
    if (n.isNotEmpty) return n.split(RegExp(r'\s+')).first;
    return email.contains('@') ? email.split('@').first : 'there';
  }

  String get displayName => name.trim().isNotEmpty ? name.trim() : email;
}

final myProfileProvider = FutureProvider<MyProfile?>((ref) async {
  final uid = ref.watch(authProvider.select((a) => a.userId));
  final email = ref.watch(authProvider.select((a) => a.email)) ?? '';
  if (uid == null) return null;
  final row = await Supabase.instance.client
      .from('profiles')
      .select('full_name, avatar_url, email')
      .eq('user_id', uid)
      .maybeSingle();
  return MyProfile(
    name: '${row?['full_name'] ?? ''}',
    email: '${row?['email'] ?? email}',
    avatarUrl: row?['avatar_url'] as String?,
  );
});

/// Same rules as the web profile form (migration 008): the photo goes to
/// `avatars/<user id>/avatar-<ts>.<ext>` — the bucket policy only accepts the
/// caller's own folder — and name + url are written to the caller's own
/// `profiles` row (RLS: own row only).
Future<void> saveMyProfile(
  WidgetRef ref, {
  required String name,
  File? photo,
  bool removePhoto = false,
}) async {
  final sb = Supabase.instance.client;
  final uid = sb.auth.currentUser?.id;
  if (uid == null) throw StateError('Not signed in');
  final current = ref.read(myProfileProvider).value;
  String? avatar = removePhoto ? null : current?.avatarUrl;
  if (photo != null) {
    final ext = photo.path.split('.').last.toLowerCase();
    final safeExt = const {'jpg', 'jpeg', 'png', 'webp'}.contains(ext)
        ? ext
        : 'jpg';
    final path =
        '$uid/avatar-${DateTime.now().millisecondsSinceEpoch}.$safeExt';
    await sb.storage
        .from('avatars')
        .upload(
          path,
          photo,
          fileOptions: FileOptions(
            upsert: true,
            cacheControl: '3600',
            contentType: 'image/${safeExt == 'jpg' ? 'jpeg' : safeExt}',
          ),
        );
    avatar = sb.storage.from('avatars').getPublicUrl(path);
  }
  await sb
      .from('profiles')
      .update({'full_name': name.trim(), 'avatar_url': avatar})
      .eq('user_id', uid);
  ref.invalidate(myProfileProvider);
}
