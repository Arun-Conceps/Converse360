import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'auth.dart';

/// Per signed-in user (C2-06). One global flag meant that the Agent turning
/// the lock on switched it on for Management and Campaign on the same phone
/// too. The pre-1.6.2 global key is handed to the first user to load it.
const _legacyKey = 'app_lock_enabled';
String lockPrefKey(String userId) => 'app_lock_enabled:$userId';

/// How a lock prompt ended. QA-07: this used to be a bool, so cancelling the
/// prompt and "this phone has no fingerprint" were the same `false`, and a
/// cancel was answered with "set up a fingerprint first".
enum LockResult { ok, cancelled, notSetUp, lockedOut, failed }

/// Pure: the exception code's meaning for the person holding the phone.
LockResult lockResultFor(LocalAuthExceptionCode code) => switch (code) {
  LocalAuthExceptionCode.userCanceled ||
  LocalAuthExceptionCode.systemCanceled ||
  LocalAuthExceptionCode.timeout ||
  LocalAuthExceptionCode.userRequestedFallback => LockResult.cancelled,
  LocalAuthExceptionCode.noCredentialsSet ||
  LocalAuthExceptionCode.noBiometricsEnrolled ||
  LocalAuthExceptionCode.noBiometricHardware => LockResult.notSetUp,
  LocalAuthExceptionCode.temporaryLockout ||
  LocalAuthExceptionCode.biometricLockout => LockResult.lockedOut,
  _ => LockResult.failed,
};

/// What to say, or null when nothing needs saying (success, or a cancel the
/// person chose themselves).
/// What the lock screen says after an unlock attempt, or null.
String? unlockResultMessage(LockResult r) => switch (r) {
  LockResult.ok || LockResult.cancelled => null,
  LockResult.notSetUp => 'This phone has no fingerprint or screen lock any more. Sign out, then sign in with your password.',
  LockResult.lockedOut =>
    'Too many attempts. Unlock your phone with its PIN, then tap Unlock.',
  LockResult.failed => 'Could not confirm it is you. Tap Unlock to try again.',
};

String? lockResultMessage(LockResult r, {required bool turningOn}) =>
    switch (r) {
      LockResult.ok || LockResult.cancelled => null,
      LockResult.notSetUp =>
        'Set up a fingerprint or screen lock on this phone first.',
      LockResult.lockedOut =>
        'Too many attempts. Unlock your phone with its PIN, then try again.',
      LockResult.failed =>
        turningOn
            ? 'Could not turn on the app lock. Try again.'
            : 'Could not confirm it is you.',
    };

/// Device-local biometric / screen-lock gate. It protects the app on THIS phone
/// only; it is not an account credential and the server never sees it.
class AppLockState {
  const AppLockState({
    this.enabled = false,
    this.locked = false,
    this.loaded = false,
  });
  final bool enabled;
  final bool locked;
  final bool loaded;
  AppLockState copyWith({bool? enabled, bool? locked, bool? loaded}) =>
      AppLockState(
        enabled: enabled ?? this.enabled,
        locked: locked ?? this.locked,
        loaded: loaded ?? this.loaded,
      );
}

class AppLock extends Notifier<AppLockState> {
  final _auth = LocalAuthentication();
  DateTime? _backgroundedAt;

  /// Re-lock only after this long away, so answering a text does not cost a
  /// fingerprint every time.
  static const grace = Duration(seconds: 30);

  /// N-11: what decides "starts locked" is whether a PASSWORD was typed in
  /// this run of the app, not whether this is the first build. The old
  /// first-build flag was spent before a restored session reached us (and on
  /// a phone that kills the app in the background, every return is a cold
  /// start), so the app opened with no prompt at all. Switching to another
  /// user with a password still does not lock: they have just proved it.
  String? _userId;

  @override
  AppLockState build() {
    final uid = ref.watch(authProvider.select((s) => s.userId));
    _userId = uid;
    if (uid == null) {
      // Signed out: nothing to protect, and nobody's setting applies.
      return const AppLockState(loaded: true);
    }
    _load(uid, lockOnStart: !AuthController.passwordSignInThisRun);
    return const AppLockState();
  }

  Future<void> _load(String uid, {required bool lockOnStart}) async {
    final p = await SharedPreferences.getInstance();
    var on = p.getBool(lockPrefKey(uid));
    if (on == null && p.containsKey(_legacyKey)) {
      on = p.getBool(_legacyKey) ?? false;
      await p.setBool(lockPrefKey(uid), on);
      await p.remove(_legacyKey);
    }
    on ??= false;
    // A lock this phone can no longer answer (fingerprint and screen lock
    // removed since it was turned on) would lock the app for good: every
    // prompt ends "not set up" and turning it off needs a prompt too. With no
    // screen lock the phone itself is open, so there is nothing left to guard.
    if (on && !await _supportedSafely) {
      on = false;
      await p.setBool(lockPrefKey(uid), false);
    }
    if (_userId != uid) return; // a newer user took over while we read
    state = AppLockState(enabled: on, locked: on && lockOnStart, loaded: true);
  }

  Future<bool> get supported async =>
      await _auth.isDeviceSupported() || await _auth.canCheckBiometrics;

  Future<bool> get _supportedSafely async {
    try {
      return await supported;
    } catch (_) {
      return true; // unsure: keep the person's setting
    }
  }

  Future<LockResult> _prompt(String reason) async {
    try {
      final ok = await _auth.authenticate(localizedReason: reason);
      // A plain `false` is the prompt closing without a match.
      return ok ? LockResult.ok : LockResult.cancelled;
    } on LocalAuthException catch (e) {
      return lockResultFor(e.code);
    } catch (_) {
      return LockResult.failed;
    }
  }

  Future<LockResult> unlock() async {
    final r = await _prompt('Unlock Converse360');
    if (r == LockResult.ok) state = state.copyWith(locked: false);
    return r;
  }

  /// Turning it on or off both require proving it is you.
  Future<LockResult> setEnabled(bool on) async {
    if (on && !await supported) return LockResult.notSetUp;
    final r = await _prompt(
      on ? 'Confirm to turn on app lock' : 'Confirm to turn off app lock',
    );
    if (r != LockResult.ok) return r;
    final uid = _userId;
    if (uid == null) return LockResult.failed;
    final p = await SharedPreferences.getInstance();
    await p.setBool(lockPrefKey(uid), on);
    state = state.copyWith(enabled: on, locked: false);
    return LockResult.ok;
  }

  /// Keeps the FIRST moment it left: `hidden` and `paused` both arrive on the
  /// way out, and the second must not restart the clock.
  void wentToBackground() => _backgroundedAt ??= DateTime.now();

  /// Returns true when this return re-locked the app, so the caller can tell a
  /// fresh lock from coming back to a screen that was already locked.
  bool cameToForeground() {
    final relock = shouldRelock(
      enabled: state.enabled,
      locked: state.locked,
      awayAt: _backgroundedAt,
      now: DateTime.now(),
    );
    _backgroundedAt = null;
    if (relock) state = state.copyWith(locked: true);
    return relock;
  }
}

/// Pure: which lifecycle states start the away clock.
///
/// 1.6.5 retest (N-11, 1 run in 3): during a phone call the app came back
/// unlocked after 70 seconds. A call screen or another app's pop-up over
/// Converse360 often reports only `inactive`, never `hidden`/`paused`, so
/// the clock never started. `inactive` counts now. Our OWN fingerprint
/// prompt also reports `inactive`; LockGate ignores lifecycle events while
/// it is prompting, so that does not count as leaving.
bool countsAsAway(AppLifecycleState s) =>
    s == AppLifecycleState.inactive ||
    s == AppLifecycleState.hidden ||
    s == AppLifecycleState.paused;

/// Pure: whether coming back after [awayAt] locks the app.
bool shouldRelock({
  required bool enabled,
  required bool locked,
  required DateTime? awayAt,
  required DateTime now,
}) =>
    enabled &&
    !locked &&
    awayAt != null &&
    now.difference(awayAt) > AppLock.grace;

final appLockProvider = NotifierProvider<AppLock, AppLockState>(AppLock.new);
