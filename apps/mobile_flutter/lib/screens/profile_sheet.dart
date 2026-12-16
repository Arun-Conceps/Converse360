import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../core/inbox_logic.dart';
import '../core/theme.dart';
import '../state/profile.dart';
import '../ui/c2.dart' show toast;
import '../ui/widgets.dart';
import '../core/errors.dart';

/// The person's photo, or their initials on a soft tint.
class ProfileAvatar extends ConsumerWidget {
  const ProfileAvatar({super.key, this.size = 46, this.file});
  final double size;

  /// A photo picked but not saved yet (edit sheet preview).
  final File? file;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(myProfileProvider).value;
    final ImageProvider? img = file != null
        ? FileImage(file!)
        : (p?.avatarUrl?.isNotEmpty ?? false)
        ? NetworkImage(p!.avatarUrl!)
        : null;
    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: C.surface,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.10),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: CircleAvatar(
        backgroundColor: C.accentSoft,
        foregroundImage: img,
        child: Text(
          initials(p?.displayName ?? '?'),
          style: TextStyle(
            color: C.accent,
            fontWeight: FontWeight.w600,
            fontSize: size * 0.32,
          ),
        ),
      ),
    );
  }
}

Future<void> showEditProfile(BuildContext context) =>
    showAppSheet<void>(context, builder: (_) => const _EditProfile());

class _EditProfile extends ConsumerStatefulWidget {
  const _EditProfile();
  @override
  ConsumerState<_EditProfile> createState() => _EditProfileState();
}

class _EditProfileState extends ConsumerState<_EditProfile> {
  late final _name = TextEditingController(
    text: ref.read(myProfileProvider).value?.name,
  );
  File? _photo;
  bool _remove = false;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _pick(ImageSource src) async {
    final f = await ImagePicker().pickImage(
      source: src,
      imageQuality: 85,
      maxWidth: 800,
    );
    if (f != null) {
      setState(() {
        _photo = File(f.path);
        _remove = false;
      });
    }
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) {
      toast(context, 'Enter your name');
      return;
    }
    setState(() => _busy = true);
    try {
      await saveMyProfile(
        ref,
        name: _name.text,
        photo: _photo,
        removePhoto: _remove,
      );
      if (mounted) {
        Navigator.of(context).pop();
        toast(context, 'Profile updated');
      }
    } catch (e) {
      if (mounted) toast(context, 'Could not save. ${friendlyError(e)}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = ref.watch(myProfileProvider).value;
    final hasPhoto =
        _photo != null || (!_remove && (p?.avatarUrl?.isNotEmpty ?? false));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Edit profile',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 16),
        Center(
          child: _remove && _photo == null
              ? Container(
                  width: 92,
                  height: 92,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: C.accentSoft,
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    initials(_name.text.isEmpty ? '?' : _name.text),
                    style: TextStyle(
                      color: C.accent,
                      fontSize: 30,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                )
              : ProfileAvatar(size: 92, file: _photo),
        ),
        const SizedBox(height: 10),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          children: [
            TextButton.icon(
              onPressed: _busy ? null : () => _pick(ImageSource.gallery),
              icon: const Icon(Icons.photo_library_outlined),
              label: const Text('Gallery'),
            ),
            TextButton.icon(
              onPressed: _busy ? null : () => _pick(ImageSource.camera),
              icon: const Icon(Icons.photo_camera_outlined),
              label: const Text('Camera'),
            ),
            if (hasPhoto)
              TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: C.bad),
                onPressed: _busy
                    ? null
                    : () => setState(() {
                        _photo = null;
                        _remove = true;
                      }),
                icon: const Icon(Icons.delete_outline),
                label: const Text('Remove'),
              ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _name,
          textCapitalization: TextCapitalization.words,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(labelText: 'Your name'),
        ),
        const SizedBox(height: 10),
        Text(
          p?.email ?? '',
          style: TextStyle(color: C.muted, fontSize: 13),
        ),
        const SizedBox(height: 4),
        Text(
          'Your name and photo are shown to your team in every workspace.',
          style: TextStyle(color: C.muted, fontSize: 12.5),
        ),
        const SizedBox(height: 18),
        AppButton('Save', primary: true, loading: _busy, onPressed: _save),
      ],
    );
  }
}
