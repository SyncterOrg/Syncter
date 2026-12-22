import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ffi/repository.dart' show FfiException;
import 'engine_vault.dart';

final engineVaultProvider = Provider<EngineVault>((ref) => EngineVault());

/// Where the app stands with the local vault.
///
/// `checking` while the engine answers. `uninitialized` on a first run.
/// `recoveryKey` after a vault was made or converted, until the person saves
/// the recovery key. `locked` when the vault must be opened with the recovery
/// key, or an old password vault must convert once.
enum VaultGateState { checking, uninitialized, locked, recoveryKey, unlocked }

final vaultGateControllerProvider =
    NotifierProvider<VaultGateController, VaultGateState>(
      VaultGateController.new,
    );

class VaultGateController extends Notifier<VaultGateState> {
  String? _pendingRecoveryKey;
  EngineVaultStatus? _status;

  EngineVault get _vault => ref.read(engineVaultProvider);

  @override
  VaultGateState build() {
    if (kIsWeb) return VaultGateState.unlocked;
    return VaultGateState.checking;
  }

  /// The vault status the engine last reported. Null before [start].
  EngineVaultStatus? get status => _status;

  /// True when the vault is locked because this device has no key that opens
  /// it. False for every other failure, which another try may end.
  bool get keyLost => _keyLost;
  bool _keyLost = false;

  /// The recovery key to show until the person saves it.
  String? get pendingRecoveryKey => _pendingRecoveryKey;

  /// Opens the vault on launch, or sends the person to first setup, the
  /// recovery key screen or the locked screen.
  Future<void> start() async {
    if (kIsWeb) {
      state = VaultGateState.unlocked;
      return;
    }
    // The state stays what it was until the engine answers, so the open pages
    // stay when the status is read again.
    _keyLost = false;
    try {
      await _open();
    } on Object catch (error) {
      debugPrint('[VaultGate] status failed: ${_codeOf(error)}');
      state = VaultGateState.locked;
    }
  }

  static String _codeOf(Object error) =>
      error is FfiException ? '${error.code}' : '${error.runtimeType}';

  Future<void> _open() async {
    final status = await _vault.status();
    _status = status;
    if (!status.exists) {
      state = VaultGateState.uninitialized;
      return;
    }
    if (status.open) {
      state = VaultGateState.unlocked;
      return;
    }
    if (status.kind == 'passwordless') {
      try {
        await _vault.open();
        state = VaultGateState.unlocked;
      } on Object catch (error) {
        final code = _codeOf(error);
        debugPrint('[VaultGate] open failed: $code');
        _keyLost =
            code == 'DEVICE_KEY_MISSING' || code == 'vault_bad_credentials';
        state = VaultGateState.locked;
      }
      return;
    }
    state = VaultGateState.locked;
  }

  /// First setup without an account: the vault is made at once, and the
  /// recovery key screen follows.
  Future<void> createVault() async {
    final status = await _vault.status();
    _status = status;
    // After the account's session ended, this device's vault is still here and
    // open; it gets a recovery key the person sees instead of a second vault.
    _pendingRecoveryKey = status.exists && status.open
        ? await _vault.renewRecoveryKey()
        : await _vault.createVault();
    state = VaultGateState.recoveryKey;
  }

  /// Makes the vault without a screen when none exists yet, so an account
  /// sign-up or sign-in on a first run can open it. Its recovery key is not
  /// shown: the account keeps the backup keys, and the device has none yet.
  Future<void> ensureVault() async {
    // The web build has no engine vault; its account keys live in the engine's memory.
    if (kIsWeb) return;
    final status = await _vault.status();
    _status = status;
    if (status.exists) return;
    await _vault.createVault();
    _status = await _vault.status();
  }

  /// Converts an old password vault, once. The recovery key screen follows.
  Future<void> convertPasswordVault(String password) async {
    _pendingRecoveryKey = await _vault.convertPasswordVault(password);
    state = VaultGateState.recoveryKey;
  }

  /// Opens a vault on a device that lost its key.
  Future<void> reopenWithRecoveryKey(String recoveryKey) async {
    await _vault.reopenWithRecoveryKey(recoveryKey);
    _status = await _vault.status();
    state = VaultGateState.unlocked;
  }

  /// The person ticked "I saved my recovery key". Records it and opens the
  /// app. The key is dropped from memory.
  Future<void> confirmRecoveryKeySaved() async {
    await _vault.confirmRecoveryKeySaved();
    _pendingRecoveryKey = null;
    _status = await _vault.status();
    state = VaultGateState.unlocked;
  }

  /// Puts a vault that does not open aside, so the person can start again on
  /// this device. The vault and its key are kept under another name.
  Future<void> setVaultAside() async {
    await _vault.setAside();
    await start();
  }

  /// Re-reads the status after a change made elsewhere.
  Future<void> refresh() => start();

  /// The engine dropped this device's keys: the first-run screen replaces the
  /// app until the person signs in again.
  void showFirstRun() {
    state = VaultGateState.uninitialized;
  }
}
