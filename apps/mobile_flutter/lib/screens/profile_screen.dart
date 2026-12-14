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
import '../state/access.dart';
import '../ui/c2.dart' show toast, ownRoleLabel;
import '../ui/widgets.dart';
import 'profile_sheet.dart';
import '../core/errors.dart';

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
    if (f == null || !mounted) return;
    // QA-06: a picked photo used to sit in this screen until "Save changes",
    // and leaving discarded it without a word. It is saved now, on its own:
    // the stored name goes with it, so an unfinished name edit is not
    // committed by accident.
    final photo = File(f.path);
    setState(() {
      _photo = photo;
      _busy = true;
    });
    try {
      final stored = ref.read(myProfileProvider).value?.name ?? '';
      await saveMyProfile(ref, name: stored, photo: photo);
      if (mounted) toast(context, 'Photo updated');
    } catch (e) {
      if (mounted) {
        setState(() => _photo = null);
        toast(context, 'Could not save the photo. Try again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The name differs from what is saved.
  bool get _dirty {
    final saved = ref.read(myProfileProvider).value?.name ?? '';
    return _loaded && _name.text.trim() != saved.trim();
  }

  Future<bool> _confirmDiscard() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Discard your changes?'),
        content: const Text('Your new name has not been saved.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep editing'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) {
      toast(context, 'Enter your full name');
      return;
    }
    setState(() => _busy = true);
    try {
      // The photo, if any, was saved when it was picked.
      await saveMyProfile(ref, name: _name.text);
      if (mounted) toast(context, 'Profile saved');
    } catch (e) {
      if (mounted) toast(context, 'Could not save. ${friendlyError(e)}');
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
    final access = ref.watch(accessProvider).value;
    final roleText = ownRoleLabel(
      role,
      campaignManager: access?.createCampaigns ?? false,
      campaignApprover: access?.approveCampaigns ?? false,
    );
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _confirmDiscard() && context.mounted) {
          _name.text = ref.read(myProfileProvider).value?.name ?? '';
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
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
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    TextField(
                      controller: _name,
                      // Rebuild so PopScope knows whether there is an edit.
                      onChanged: (_) => setState(() {}),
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
                      controller: TextEditingController(text: roleText),
                      decoration: const InputDecoration(
                        labelText: 'Role in this workspace',
                        prefixIcon: Icon(Icons.badge_outlined),
                      ),
                    ),
                    AppButton(
                      'Save changes',
                      primary: _dirty,
                      loading: _busy,
                      onPressed: _save,
                    ),
                  ],
                ),
              ),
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
                  onTap: () => showChangePassword(context),
                ),
              ),
              const SizedBox(height: 14),
              const FingerprintCard(),
              const SizedBox(height: 14),
              const AppearanceCard(),
              const SizedBox(height: 14),
            ],
          ),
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
      final r = await ref.read(appLockProvider.notifier).setEnabled(v);
      final msg = lockResultMessage(r, turningOn: v);
      if (msg != null && context.mounted) toast(context, msg);
    }

    return Container(
      decoration: cardDecoration(radius: 22),
      // C2-16: one node, so the switch is announced with its name.
      child: MergeSemantics(
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 6,
          ),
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
      ),
    );
  }
}

/// Opens "Change password" (QA-04). Reachable from My profile and from
/// More → Account, because at the bottom of My profile alone it went
/// unfound in QA.
Future<void> showChangePassword(BuildContext context) =>
    showAppSheet<void>(context, builder: (_) => const ChangePasswordSheet());

/// Asks for the CURRENT password as well as the new one, like the web form:
/// without it, anyone holding an unlocked phone could take the account over
/// (the earlier sheet went straight to `updateUser`).
class ChangePasswordSheet extends ConsumerStatefulWidget {
  const ChangePasswordSheet({super.key});
  @override
  ConsumerState<ChangePasswordSheet> createState() =>
      _ChangePasswordSheetState();
}

class _ChangePasswordSheetState extends ConsumerState<ChangePasswordSheet> {
  final _current = TextEditingController();
  final _pw = TextEditingController();
  final _again = TextEditingController();
  bool _busy = false;
  bool _show = false;
  String? _error;

  @override
  void dispose() {
    _current.dispose();
    _pw.dispose();
    _again.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_current.text.isEmpty) {
      setState(() => _error = 'Enter your current password.');
      return;
    }
    final problem = newPasswordProblem(
      _pw.text,
      _again.text,
      current: _current.text,
    );
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final msg = await ref
        .read(authProvider.notifier)
        .changePassword(_current.text, _pw.text);
    if (!mounted) return;
    if (msg != null) {
      setState(() {
        _busy = false;
        _error = msg;
      });
      return;
    }
    // Keep this phone signed in; end every other session. Best effort: the
    // password has already changed, which is what the person asked for.
    try {
      await Supabase.instance.client.auth.signOut(scope: SignOutScope.others);
    } catch (_) {}
    if (!mounted) return;
    Navigator.of(context).pop();
    toast(context, 'Password changed. Other devices were signed out.');
  }

  Widget _field(
    TextEditingController c,
    String label,
    List<String> hints, {
    bool eye = false,
  }) => TextField(
    controller: c,
    enabled: !_busy,
    obscureText: !_show,
    autocorrect: false,
    enableSuggestions: false,
    enableIMEPersonalizedLearning: false,
    autofillHints: hints,
    onChanged: (_) => setState(() => _error = null),
    decoration: InputDecoration(
      labelText: label,
      prefixIcon: const Icon(Icons.lock_outline),
      suffixIcon: eye
          ? IconButton(
              tooltip: _show ? 'Hide passwords' : 'Show passwords',
              icon: Icon(_show ? Icons.visibility_off : Icons.visibility),
              onPressed: () => setState(() => _show = !_show),
            )
          : null,
    ),
  );

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        const Text(
          'Change password',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
        _field(_current, 'Current password', const [
          AutofillHints.password,
        ], eye: true),
        _field(_pw, 'New password', const [AutofillHints.newPassword]),
        _field(_again, 'Confirm new password', const [
          AutofillHints.newPassword,
        ]),
        if (_error != null)
          Text(_error!, style: TextStyle(color: C.bad, fontSize: 13.5)),
        Text(
          'At least $minPasswordLength characters. Other phones and browsers '
          'signed in to this account will be signed out.',
          style: TextStyle(color: C.muted, fontSize: 12.5),
        ),
        AppButton(
          'Change password',
          primary: true,
          loading: _busy,
          onPressed: _save,
        ),
      ],
    ),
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
