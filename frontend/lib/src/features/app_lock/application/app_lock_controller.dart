import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/database/app_database.dart' show appDatabaseProvider;
import '../data/app_lock_biometrics.dart';
import '../data/app_lock_store.dart';

part 'app_lock_controller.g.dart';

class AppLockState {
  const AppLockState({
    this.mode = AppLockMode.off,
    this.autoLock = AppLockAutoLock.oneMinute,
    this.locked = false,
    this.biometricsAvailable = false,
    this.loaded = false,
    this.unreadable = false,
    this.tries = const AppLockTries(),
  });

  final AppLockMode mode;
  final AppLockAutoLock autoLock;

  /// The screens are covered by the lock until the person unlocks them.
  final bool locked;

  /// Biometrics can unlock on this device.
  final bool biometricsAvailable;

  /// The saved settings have been read, or could not be read.
  final bool loaded;

  /// The settings could not be read, although a lock was on.
  final bool unreadable;

  /// The wrong PINs or app passwords in a row.
  final AppLockTries tries;

  /// The app's screens stay hidden: they are locked, or it is not known yet
  /// whether they are.
  bool get covered => locked || !loaded;

  AppLockState copyWith({
    AppLockMode? mode,
    AppLockAutoLock? autoLock,
    bool? locked,
    bool? biometricsAvailable,
    bool? loaded,
    bool? unreadable,
    AppLockTries? tries,
  }) {
    return AppLockState(
      mode: mode ?? this.mode,
      autoLock: autoLock ?? this.autoLock,
      locked: locked ?? this.locked,
      biometricsAvailable: biometricsAvailable ?? this.biometricsAvailable,
      loaded: loaded ?? this.loaded,
      unreadable: unreadable ?? this.unreadable,
      tries: tries ?? this.tries,
    );
  }
}

/// The optional app lock: it covers the app's screens on start and after the
/// chosen idle time. Background work is not touched.
@Riverpod(keepAlive: true)
class AppLockController extends _$AppLockController {
  DateTime? _pausedAt;
  // The system's own biometric window takes the focus from the app.
  bool _checkingBiometrics = false;
  Future<void>? _loading;

  @override
  AppLockState build() {
    _loading = _load();
    return const AppLockState();
  }

  /// Completes once the saved settings are read.
  Future<void> get ready => _loading ?? Future<void>.value();

  /// Reads the settings again after they could not be read.
  Future<void> reload() => _loading = _load();

  Future<void> _load() async {
    final store = ref.read(appLockStoreProvider);
    try {
      final mode = await store.readMode();
      final loaded = AppLockState(
        mode: mode,
        autoLock: await store.readAutoLock(),
        // A set-up lock starts locked.
        locked: mode != AppLockMode.off,
        loaded: true,
        tries: await store.readTries(),
      );
      if (!ref.mounted) return;
      state = loaded;
    } on Object catch (error) {
      debugPrint(
        '[AppLockController] settings unreadable: ${error.runtimeType}',
      );
      // A lock that was on stays on. Without one, a storage error must not
      // keep the person out of the app.
      final wasOn = await store.wasOn();
      if (!ref.mounted) return;
      state = AppLockState(locked: wasOn, unreadable: wasOn, loaded: true);
    }
    final biometrics = await ref.read(appLockBiometricsProvider).isAvailable();
    if (ref.mounted) state = state.copyWith(biometricsAvailable: biometrics);
  }

  /// The person left the app at [now]. Losing the focus, hiding and pausing
  /// follow each other: the first one counts.
  void onPaused(DateTime now) {
    if (state.locked || _checkingBiometrics) return;
    _pausedAt ??= now;
  }

  /// The app came back at [now]. It locks when the idle time has passed.
  void onResumed(DateTime now) {
    final pausedAt = _pausedAt;
    _pausedAt = null;
    if (!state.loaded || state.mode == AppLockMode.off || pausedAt == null) {
      return;
    }
    final idle = now.difference(pausedAt).inSeconds;
    // Below zero: the clock was set back, so nobody knows how long it was.
    if (idle < 0 || idle >= state.autoLock.seconds) {
      state = state.copyWith(locked: true);
    }
  }

  /// Checks a PIN or app password. Returns true and opens the screens when it
  /// matches.
  Future<bool> unlockWithSecret(String secret) async {
    final matches = await verifySecret(secret);
    if (matches) {
      state = state.copyWith(locked: false);
    } else {
      debugPrint('[AppLockController] unlock refused');
    }
    return matches;
  }

  /// Asks the platform for biometrics. Returns true and opens the screens when
  /// the check passes.
  Future<bool> unlockWithBiometrics() async {
    final passed = await _biometrics('Unlock Syncter');
    if (passed) state = state.copyWith(locked: false);
    return passed;
  }

  /// True when [secret] is the saved PIN or app password. The lock stays as it
  /// is, so settings can ask for the current one before a change. Wrong tries
  /// are counted; while the person must wait, the answer is no.
  Future<bool> verifySecret(String secret) async {
    if (state.tries.waitAt(DateTime.now()) != null) return false;
    final store = ref.read(appLockStoreProvider);
    final matches = await store.matchesSecret(secret);
    if (matches && state.tries.failed == 0) return true;
    final tries = matches
        ? const AppLockTries()
        : state.tries.wrong(DateTime.now());
    state = state.copyWith(tries: tries);
    try {
      await store.writeTries(tries);
    } on Object catch (error) {
      debugPrint('[AppLockController] tries not saved: ${error.runtimeType}');
    }
    return matches;
  }

  /// Asks the platform for biometrics to confirm a change. Changes nothing.
  Future<bool> verifyBiometrics() =>
      _biometrics('Confirm your change to the app lock');

  Future<bool> _biometrics(String reason) async {
    _checkingBiometrics = true;
    try {
      return await ref.read(appLockBiometricsProvider).authenticate(reason);
    } finally {
      _checkingBiometrics = false;
    }
  }

  /// Opens the screens after the person proved who they are with the account
  /// password or the recovery key. The lock is then off until a new one is set.
  Future<void> clearAfterRecovery() async {
    try {
      await ref.read(appLockStoreProvider).writeMode(AppLockMode.off);
      await ref.read(appLockStoreProvider).writeTries(const AppLockTries());
    } on Object catch (error) {
      // The person proved who they are; the lock comes back at the next start.
      debugPrint('[AppLockController] lock not cleared: ${error.runtimeType}');
    }
    state = state.copyWith(
      mode: AppLockMode.off,
      locked: false,
      unreadable: false,
      tries: const AppLockTries(),
    );
  }

  /// Turns the lock off on a device without a vault: nothing is behind it, and
  /// nobody could prove who they are. An iPhone keeps the lock in its Keychain
  /// when the app is deleted, so a new installation starts with it.
  Future<void> clearWithoutVault() async {
    await ready;
    if (state.mode != AppLockMode.off || state.locked) {
      await clearAfterRecovery();
    }
  }

  /// Turns the lock on with [mode]. PIN and app password need [secret]; the
  /// biometric mode needs none.
  Future<void> turnOn(AppLockMode mode, {String? secret}) async {
    assert(mode != AppLockMode.off, 'use turnOff');
    final store = ref.read(appLockStoreProvider);
    if (mode == AppLockMode.pin || mode == AppLockMode.password) {
      assert(
        secret != null && secret.isNotEmpty,
        'a PIN or password is needed',
      );
      await store.writeSecret(mode, secret!);
    } else {
      await store.writeMode(mode);
    }
    state = state.copyWith(mode: mode);
  }

  Future<void> turnOff() async {
    await ref.read(appLockStoreProvider).writeMode(AppLockMode.off);
    state = state.copyWith(mode: AppLockMode.off, locked: false);
  }

  Future<void> setAutoLock(AppLockAutoLock value) async {
    await ref.read(appLockStoreProvider).writeAutoLock(value);
    state = state.copyWith(autoLock: value);
  }
}

@Riverpod(keepAlive: true)
AppLockStore appLockStore(Ref ref) =>
    SecureAppLockStore(database: ref.watch(appDatabaseProvider));
