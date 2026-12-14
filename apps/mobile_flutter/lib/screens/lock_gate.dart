import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme.dart';
import '../state/app_lock.dart';
import '../state/auth.dart';
import '../ui/brand.dart';
import '../ui/widgets.dart';

/// Wraps the whole app. While locked, the app UI is not even built underneath,
/// so a screenshot or the task switcher shows only this.
class LockGate extends ConsumerStatefulWidget {
  const LockGate({super.key, required this.child});
  final Widget child;
  @override
  ConsumerState<LockGate> createState() => _LockGateState();
}

class _LockGateState extends ConsumerState<LockGate>
    with WidgetsBindingObserver {
  bool _prompting = false;
  String? _message;
  bool _autoPrompted = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    // QA-07: the fingerprint prompt is a window of its own, so showing it
    // pauses this app and closing it (Cancel, Back) resumes it. Prompting on
    // every resume therefore answered each Cancel with a new prompt, for
    // ever, and our own lock screen with its Sign out never got the screen.
    // Our own prompt is not "leaving the app".
    if (_prompting) return;
    final lock = ref.read(appLockProvider.notifier);
    if (s == AppLifecycleState.hidden || s == AppLifecycleState.paused) {
      lock.wentToBackground();
    }
    // A return that re-locks resets the one automatic prompt; build() shows
    // it. Coming back to a screen that was ALREADY locked shows that screen
    // and its Unlock / Sign out, and prompts again only when asked.
    if (s == AppLifecycleState.resumed && lock.cameToForeground()) {
      _autoPrompted = false;
    }
  }

  Future<void> _unlock() async {
    if (_prompting) return;
    _prompting = true;
    final r = await ref.read(appLockProvider.notifier).unlock();
    _prompting = false;
    // QA-07: say why it is still locked, instead of an Unlock button that
    // silently does nothing after a lockout.
    if (mounted) setState(() => _message = unlockResultMessage(r));
  }

  Future<void> _signOut() async {
    setState(() => _message = null);
    await ref.read(authProvider.notifier).signOut();
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(appLockProvider);
    if (!s.loaded) return ColoredBox(color: C.bg);
    if (!s.locked) {
      _message = null;
      _autoPrompted = false;
      return widget.child;
    }
    // Prompt once on its own; after that the person taps Unlock. Re-prompting
    // on every rebuild would fight a lockout message for the screen.
    if (!_autoPrompted) {
      _autoPrompted = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _unlock());
    }
    return Scaffold(
      backgroundColor: C.bg,
      body: SafeArea(
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 20,
            children: [
              const BrandWordmark(width: 220),
              Icon(Icons.lock_outline, size: 34, color: C.muted),
              const Text(
                'Converse360 is locked',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              if (_message != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 32),
                  child: Text(
                    _message!,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: C.bad, fontSize: 13.5),
                  ),
                ),
              SizedBox(
                width: 220,
                child: AppButton('Unlock', primary: true, onPressed: _unlock),
              ),
              TextButton(onPressed: _signOut, child: const Text('Sign out')),
            ],
          ),
        ),
      ),
    );
  }
}
