import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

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
  });

  final AppLockMode mode;
  final AppLockAutoLock autoLock;

  /// The screens are covered by the lock until the person unlocks them.
  final bool locked;

  /// Biometrics can unlock on this device.
  final bool biometricsAvailable;

  /// The saved settings have been read.
  final bool loaded;

  AppLockState copyWith({
    AppLockMode? mode,
    AppLockAutoLock? autoLock,
    bool? locked,
    bool? biometricsAvailable,
    bool? loaded,
  }) {
    return AppLockState(
      mode: mode ?? this.mode,
      autoLock: autoLock ?? this.autoLock,
      locked: locked ?? this.locked,
      biometricsAvailable: biometricsAvailable ?? this.biometricsAvailable,
      loaded: loaded ?? this.loaded,
    );
  }
}

/// The optional app lock: it covers the app's screens on start and after the
/// chosen idle time. Background work is not touched.
@riverpod
class AppLockController extends _$AppLockController {
  DateTime? _pausedAt;
  Future<void>? _loading;

  @override
  AppLockState build() {
    _loading = _load();
    return const AppLockState();
  }

  /// Completes once the saved settings are read.
  Future<void> get ready => _loading ?? Future<void>.value();

  Future<void> _load() async {
    final AppLockMode mode;
    final AppLockAutoLock autoLock;
    try {
      final store = ref.read(appLockStoreProvider);
      mode = await store.readMode();
      autoLock = await store.readAutoLock();
    } on Object catch (error) {
      // Without the saved settings the lock stays off rather than blocking the
      // app on a storage error.
      debugPrint(
        '[AppLockController] settings unreadable: ${error.runtimeType}',
      );
      return;
    }
    final biometrics = await ref.read(appLockBiometricsProvider).isAvailable();
    state = AppLockState(
      mode: mode,
      autoLock: autoLock,
      // A set-up lock starts locked.
      locked: mode != AppLockMode.off,
      biometricsAvailable: biometrics,
      loaded: true,
    );
  }

  /// The app went to the background at [now].
  void onPaused(DateTime now) {
    _pausedAt = now;
  }

  /// The app came back at [now]. It locks when the idle time has passed.
  void onResumed(DateTime now) {
    final pausedAt = _pausedAt;
    _pausedAt = null;
    if (!state.loaded || state.mode == AppLockMode.off || pausedAt == null) {
      return;
    }
    final idle = now.difference(pausedAt).inSeconds;
    if (idle >= state.autoLock.seconds) {
      state = state.copyWith(locked: true);
    }
  }

  /// Checks a PIN or app password. Returns true and opens the screens when it
  /// matches.
  Future<bool> unlockWithSecret(String secret) async {
    final matches = await ref.read(appLockStoreProvider).matchesSecret(secret);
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
    final passed = await ref
        .read(appLockBiometricsProvider)
        .authenticate('Unlock Syncter');
    if (passed) state = state.copyWith(locked: false);
    return passed;
  }

  /// True when [secret] is the saved PIN or app password. Changes nothing, so
  /// settings can ask for the current lock before a change.
  Future<bool> verifySecret(String secret) {
    return ref.read(appLockStoreProvider).matchesSecret(secret);
  }

  /// Asks the platform for biometrics to confirm a change. Changes nothing.
  Future<bool> verifyBiometrics() {
    return ref
        .read(appLockBiometricsProvider)
        .authenticate('Confirm your change to the app lock');
  }

  /// Opens the screens after the person proved who they are with the account
  /// password or the recovery key. The lock is then off until a new one is set.
  Future<void> clearAfterRecovery() async {
    await ref.read(appLockStoreProvider).writeMode(AppLockMode.off);
    state = state.copyWith(mode: AppLockMode.off, locked: false);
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
    }
    await store.writeMode(mode);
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

@riverpod
AppLockStore appLockStore(Ref ref) => SecureAppLockStore();
