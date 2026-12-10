import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _prefKey = 'app_lock_enabled';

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
String? lockResultMessage(LockResult r, {required bool turningOn}) =>
    switch (r) {
      LockResult.ok || LockResult.cancelled => null,
      LockResult.notSetUp =>
        'Set up a fingerprint or screen lock on this phone first.',
      LockResult.lockedOut =>
        'Too many attempts. Unlock your phone with its PIN, then try again.',
      LockResult.failed => turningOn
          ? 'Could not turn on the app lock. Try again.'
          : 'Could not confirm it is you.',
    };

/// Device-local biometric / screen-lock gate. It protects the app on THIS phone
/// only; it is not an account credential and the server never sees it.
class AppLockState {
  const AppLockState({this.enabled = false, this.locked = false, this.loaded = false});
  final bool enabled;
  final bool locked;
  final bool loaded;
  AppLockState copyWith({bool? enabled, bool? locked, bool? loaded}) => AppLockState(
      enabled: enabled ?? this.enabled,
      locked: locked ?? this.locked,
      loaded: loaded ?? this.loaded);
}

class AppLock extends Notifier<AppLockState> {
  final _auth = LocalAuthentication();
  DateTime? _backgroundedAt;

  /// Re-lock only after this long away, so answering a text does not cost a
  /// fingerprint every time.
  static const grace = Duration(seconds: 30);

  @override
  AppLockState build() {
    _load();
    return const AppLockState();
  }

  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    final on = p.getBool(_prefKey) ?? false;
    // Cold start with the lock on = locked.
    state = AppLockState(enabled: on, locked: on, loaded: true);
  }

  Future<bool> get supported async =>
      await _auth.isDeviceSupported() || await _auth.canCheckBiometrics;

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

  Future<bool> unlock() async {
    final r = await _prompt('Unlock Converse360');
    if (r == LockResult.ok) state = state.copyWith(locked: false);
    return r == LockResult.ok;
  }

  /// Turning it on or off both require proving it is you.
  Future<LockResult> setEnabled(bool on) async {
    if (on && !await supported) return LockResult.notSetUp;
    final r = await _prompt(
        on ? 'Confirm to turn on app lock' : 'Confirm to turn off app lock');
    if (r != LockResult.ok) return r;
    final p = await SharedPreferences.getInstance();
    await p.setBool(_prefKey, on);
    state = state.copyWith(enabled: on, locked: false);
    return LockResult.ok;
  }

  void wentToBackground() => _backgroundedAt = DateTime.now();

  void cameToForeground() {
    final at = _backgroundedAt;
    _backgroundedAt = null;
    if (state.enabled && at != null && DateTime.now().difference(at) > grace) {
      state = state.copyWith(locked: true);
    }
  }
}

final appLockProvider = NotifierProvider<AppLock, AppLockState>(AppLock.new);
