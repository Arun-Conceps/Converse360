import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/theme.dart';
import '../state/app_lock.dart';
import '../state/appearance.dart';
import '../state/auth.dart';
import '../state/profile.dart';
import '../ui/c2.dart' show toast, roleLabel;
import '../ui/widgets.dart';
import 'profile_sheet.dart';

/// My profile: photo, name, sign-in email and role, then this phone's
/// fingerprint lock and a password change. The person, not the workspace:
/// name and photo show to teammates in every workspace (migration 096).
class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key});
  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  final _name = TextEditingController();
  bool _loaded = false;
  File? _photo;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _changePhoto() async {
    final src = await showAppSheet<ImageSource>(
      context,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('Choose from gallery'),
            onTap: () => Navigator.pop(ctx, ImageSource.gallery),
          ),
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: const Text('Take a photo'),
            onTap: () => Navigator.pop(ctx, ImageSource.camera),
          ),
        ],
      ),
    );
    if (src == null) return;
    final f = await ImagePicker().pickImage(
      source: src,
      imageQuality: 85,
      maxWidth: 800,
    );
    if (f != null) setState(() => _photo = File(f.path));
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) {
      toast(context, 'Enter your full name');
      return;
    }
    setState(() => _busy = true);
    try {
      await saveMyProfile(ref, name: _name.text, photo: _photo);
      if (mounted) {
        setState(() => _photo = null);
        toast(context, 'Profile saved');
      }
    } catch (e) {
      if (mounted) toast(context, 'Could not save: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = ref.watch(myProfileProvider).value;
    if (p != null && !_loaded) {
      _name.text = p.name;
      _loaded = true;
    }
    final role = ref.watch(authProvider).workspace?.role ?? '';
    return Scaffold(
      appBar: AppBar(title: const Text('My profile')),
      body: MaxWidth(
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            16,
            8,
            16,
            24 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            Center(
              child: Semantics(
                button: true,
                label: 'Change photo',
                child: GestureDetector(
                  onTap: _changePhoto,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      ProfileAvatar(size: 120, file: _photo),
                      Positioned(
                        right: -2,
                        bottom: 2,
                        child: Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: C.accent,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 3),
                          ),
                          child: const Icon(
                            Icons.photo_camera,
                            color: Colors.white,
                            size: 19,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Center(
              child: TextButton(
                onPressed: _changePhoto,
                child: const Text(
                  'Change photo',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Container(
              decoration: cardDecoration(radius: 22),
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 14,
                children: [
                  const Text(
                    'Details',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                  ),
                  TextField(
                    controller: _name,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                      labelText: 'Full name *',
                      prefixIcon: Icon(Icons.person_outline),
                    ),
                  ),
                  TextField(
                    enabled: false,
                    controller: TextEditingController(text: p?.email ?? ''),
                    decoration: const InputDecoration(
                      labelText: 'Email (sign-in)',
                      prefixIcon: Icon(Icons.mail_outline),
                    ),
                  ),
                  TextField(
                    enabled: false,
                    controller: TextEditingController(
                      text: role.isEmpty ? '' : roleLabel(role),
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Role in this workspace',
                      prefixIcon: Icon(Icons.badge_outlined),
                    ),
                  ),
                  AppButton('Save changes', loading: _busy, onPressed: _save),
                ],
              ),
            ),
            const SizedBox(height: 14),
            const FingerprintCard(),
            const SizedBox(height: 14),
            const AppearanceCard(),
            const SizedBox(height: 14),
            Container(
              decoration: cardDecoration(radius: 22),
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 6,
                ),
                leading: Icon(Icons.lock_outline, color: C.accent),
                title: const Text(
                  'Change password',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
                subtitle: const Text('Signs out your other devices'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => showAppSheet<void>(
                  context,
                  builder: (_) => const _ChangePassword(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Unlock with fingerprint": this phone's app lock (device-local).
class FingerprintCard extends ConsumerWidget {
  const FingerprintCard({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = ref.watch(appLockProvider).enabled;
    Future<void> toggle(bool v) async {
      final ok = await ref.read(appLockProvider.notifier).setEnabled(v);
      if (!ok && context.mounted) {
        toast(
          context,
          v
              ? 'Set up a fingerprint or screen lock on this phone first.'
              : 'Could not confirm it is you.',
        );
      }
    }

    return Container(
      decoration: cardDecoration(radius: 22),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        leading: Icon(Icons.fingerprint, color: C.accent, size: 30),
        title: const Text(
          'Unlock with fingerprint',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        subtitle: const Text('Sign in with one touch on this phone'),
        trailing: Switch(
          value: on,
          activeThumbColor: Colors.white,
          activeTrackColor: C.accent,
          onChanged: toggle,
        ),
        onTap: () => toggle(!on),
      ),
    );
  }
}

class _ChangePassword extends StatefulWidget {
  const _ChangePassword();
  @override
  State<_ChangePassword> createState() => _ChangePasswordState();
}

class _ChangePasswordState extends State<_ChangePassword> {
  final _pw = TextEditingController();
  final _again = TextEditingController();
  bool _busy = false;
  bool _show = false;

  @override
  void dispose() {
    _pw.dispose();
    _again.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_pw.text.length < 8) {
      toast(context, 'Use at least 8 characters');
      return;
    }
    if (_pw.text != _again.text) {
      toast(context, 'The two passwords do not match');
      return;
    }
    setState(() => _busy = true);
    try {
      final auth = Supabase.instance.client.auth;
      await auth.updateUser(UserAttributes(password: _pw.text));
      // Keep this phone signed in; end every other session.
      await auth.signOut(scope: SignOutScope.others);
      if (mounted) {
        Navigator.of(context).pop();
        toast(context, 'Password changed. Other devices were signed out.');
      }
    } on AuthException catch (e) {
      if (mounted) toast(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 12,
    children: [
      const Text(
        'Change password',
        style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
      ),
      TextField(
        controller: _pw,
        obscureText: !_show,
        autofillHints: const [AutofillHints.newPassword],
        decoration: InputDecoration(
          labelText: 'New password',
          prefixIcon: const Icon(Icons.lock_outline),
          suffixIcon: IconButton(
            tooltip: _show ? 'Hide password' : 'Show password',
            icon: Icon(_show ? Icons.visibility_off : Icons.visibility),
            onPressed: () => setState(() => _show = !_show),
          ),
        ),
      ),
      TextField(
        controller: _again,
        obscureText: !_show,
        decoration: const InputDecoration(
          labelText: 'Confirm new password',
          prefixIcon: Icon(Icons.lock_outline),
        ),
      ),
      Text(
        'Other phones and browsers signed in to this account '
        'will be signed out.',
        style: TextStyle(color: C.muted, fontSize: 12.5),
      ),
      AppButton('Change password', loading: _busy, onPressed: _save),
    ],
  );
}

/// Light / Dark / System for this phone.
class AppearanceCard extends ConsumerWidget {
  const AppearanceCard({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(appearanceProvider);
    return Container(
      decoration: cardDecoration(radius: 22),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            spacing: 12,
            children: [
              Icon(Icons.dark_mode_outlined, color: C.accent, size: 26),
              const Text(
                'Appearance',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<ThemeMode>(
              showSelectedIcon: false,
              style: SegmentedButton.styleFrom(
                selectedBackgroundColor: C.accent,
                selectedForegroundColor: Colors.white,
                foregroundColor: C.fg,
                side: BorderSide(color: C.border),
              ),
              segments: const [
                ButtonSegment(
                  value: ThemeMode.light,
                  icon: Icon(Icons.light_mode_outlined),
                  label: Text('Light'),
                ),
                ButtonSegment(
                  value: ThemeMode.dark,
                  icon: Icon(Icons.dark_mode_outlined),
                  label: Text('Dark'),
                ),
                ButtonSegment(
                  value: ThemeMode.system,
                  icon: Icon(Icons.settings_suggest_outlined),
                  label: Text('System'),
                ),
              ],
              selected: {mode},
              onSelectionChanged: (v) =>
                  ref.read(appearanceProvider.notifier).set(v.first),
            ),
          ),
        ],
      ),
    );
  }
}
