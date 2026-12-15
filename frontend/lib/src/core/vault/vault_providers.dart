import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'passkey_vault_service.dart';
import 'vault_models.dart';
import 'vault_service.dart';

/// Overridden in `main()` with the platform-specific vault instance.
final vaultServiceProvider = Provider<VaultService>(
  (ref) => throw StateError('VaultService was not initialised'),
);

final passkeyVaultServiceProvider = Provider<PasskeyVaultService>(
  (ref) => PasskeyVaultService(),
);

enum VaultGateState { uninitialized, locked, unlocked }

String? _recoveryCode;

class VaultGateController extends Notifier<VaultGateState> {
  VaultService get _vault => ref.read(vaultServiceProvider);

  @override
  VaultGateState build() => _stateFor(_vault.status);

  VaultGateState _stateFor(VaultStatus status) => switch (status) {
    VaultStatus.uninitialized => VaultGateState.uninitialized,
    VaultStatus.locked => VaultGateState.locked,
    VaultStatus.unlocked => VaultGateState.unlocked,
  };

  void refresh() {
    state = _stateFor(_vault.status);
  }

  /// Returns the one-time recovery code if [withRecovery] was requested.
  Future<String?> createAccount({
    required String password,
    bool withRecovery = false,
  }) async {
    _recoveryCode = await _vault.create(
      password: password,
      withRecovery: withRecovery,
    );
    state = VaultGateState.unlocked;
    return _recoveryCode;
  }

  Future<void> unlock(String password) async {
    await _vault.unlock(password);
    state = VaultGateState.unlocked;
  }

  Future<String?> createWithPasskey({
    required String credentialId,
    required String rpId,
    required String prfSalt,
    required List<int> secret,
    bool withRecovery = false,
  }) async {
    final code = await _vault.createWithPasskey(
      credentialId: credentialId,
      rpId: rpId,
      prfSalt: prfSalt,
      secret: secret,
      withRecovery: withRecovery,
    );
    state = VaultGateState.unlocked;
    return code;
  }

  Future<void> addPasskey({
    required String credentialId,
    required String rpId,
    required String prfSalt,
    required List<int> secret,
  }) => _vault.addPasskey(
    credentialId: credentialId,
    rpId: rpId,
    prfSalt: prfSalt,
    secret: secret,
  );

  Future<void> unlockWithPasskeySecret(List<int> secret) async {
    await _vault.unlockWithPasskeySecret(secret);
    state = VaultGateState.unlocked;
  }

  Future<void> removePasskey() => _vault.removePasskey();

  VaultPasskey? get passkey => _vault.passkey;

  bool get hasPasskey => _vault.hasPasskey;
  bool get passkeyOnly => _vault.passkeyOnly;

  Future<void> installRecord(VaultRecord record) async {
    await _vault.installRecord(record);
    state = VaultGateState.locked;
  }

  Future<void> unlockWithRecovery(String code) async {
    await _vault.unlockWithRecovery(code);
    state = VaultGateState.unlocked;
  }

  Future<String?> enableRecovery() async {
    final code = await _vault.enableRecovery();
    _recoveryCode = code;
    return code;
  }

  Future<void> disableRecovery() async {
    await _vault.disableRecovery();
    _recoveryCode = null;
  }

  Future<void> changePassword(String password) async {
    await _vault.changePassword(password);
  }

  void lock() {
    _vault.lock();
    state = _stateFor(_vault.status);
  }

  String? get pendingRecoveryCode => _recoveryCode;

  void clearPendingRecoveryCode() {
    _recoveryCode = null;
  }

  String? backupKey(String repositoryId) => _vault.backupKey(repositoryId);

  Future<void> setBackupKey(String repositoryId, String password) =>
      _vault.setBackupKey(repositoryId, password);

  bool get hasRecovery => _vault.hasRecovery;
}

final vaultGateControllerProvider =
    NotifierProvider<VaultGateController, VaultGateState>(
      VaultGateController.new,
    );

/// Convenience for tests/widgets that want the raw exceptions in one place.
VaultException? asVaultException(Object error) =>
    error is VaultException ? error : null;
