import 'dart:convert';

import 'vault_crypto.dart';
import 'background_vault_store.dart';
import 'vault_models.dart';
import 'vault_store.dart';

enum VaultStatus { uninitialized, locked, unlocked }

/// Local encrypted vault. One password (or later a passkey) unlocks it; the
/// vault holds the random per-backup restic passwords and other secrets.
class VaultService {
  VaultService({
    required VaultStore store,
    VaultCrypto? crypto,
    BackgroundVaultStore? backgroundStore,
    VaultKdfParams params = const VaultKdfParams(),
  }) : _store = store,
       _backgroundStore = backgroundStore,
       _crypto = crypto ?? VaultCrypto(),
       _params = params;

  final VaultStore _store;
  final BackgroundVaultStore? _backgroundStore;
  final VaultCrypto _crypto;
  final VaultKdfParams _params;

  VaultRecord? _record;
  VaultData? _data;
  List<int>? _vaultKey;
  VaultStatus _status = VaultStatus.uninitialized;

  VaultStatus get status => _status;
  bool get isUnlocked => _status == VaultStatus.unlocked;
  VaultRecord? get record => _record;
  VaultData? get data => _data;
  int get generation => _record?.generation ?? 0;
  bool get hasRecovery => _record?.recoveryEnvelope != null;
  bool get hasPasskey => _record?.passkey != null;
  bool get passkeyOnly => _record?.passkeyOnly ?? false;
  VaultPasskey? get passkey => _record?.passkey;
  VaultRecord? get currentRecord => _record;

  /// Only for the trusted recovery/sync service; never expose to UI.
  List<int>? get vaultKeyBytes =>
      _vaultKey == null ? null : List<int>.of(_vaultKey!);

  Future<void> enableBackgroundUnlock() async {
    if (!isUnlocked || _data == null) {
      throw const VaultException(
        'Unlock the vault first.',
        code: 'vault_locked',
      );
    }
    await _backgroundStore?.enable(_data!);
  }

  Future<void> disableBackgroundUnlock() async {
    await _backgroundStore?.disable();
  }

  Future<bool> backgroundUnlockEnabled() async =>
      await _backgroundStore?.isEnabled() ?? false;

  Future<bool> unlockFromBackground() async {
    final data = await _backgroundStore?.load();
    if (data == null) return false;
    _data = data;
    _status = VaultStatus.unlocked;
    return true;
  }

  Future<void> _persistBackground() async {
    if (_backgroundStore == null || _data == null) return;
    if (await _backgroundStore.isEnabled()) {
      await _backgroundStore.save(_data!);
    }
  }

  Future<VaultStatus> init() async {
    _record = await _store.read();
    _status = _record == null ? VaultStatus.uninitialized : VaultStatus.locked;
    return _status;
  }

  /// Creates a vault. Returns the recovery code when [withRecovery] is true.
  Future<String?> create({
    required String password,
    bool withRecovery = false,
  }) async {
    if (_record != null) {
      throw const VaultException(
        'A vault already exists on this device.',
        code: 'vault_exists',
      );
    }
    _validatePassword(password);

    final salt = _crypto.newSalt();
    final passwordKek = await _crypto.deriveKek(
      password: password,
      salt: salt,
      params: _params,
    );
    final vaultKey = _crypto.newVaultKey();
    final data = const VaultData();

    final passwordEnvelope = await _crypto.encrypt(
      key: passwordKek,
      plainText: vaultKey,
    );
    final dataEnvelope = await _crypto.encryptData(
      vaultKey: vaultKey,
      data: data,
    );

    VaultEnvelope? recoveryEnvelope;
    var recoverySalt = '';
    String? recoveryCode;
    if (withRecovery) {
      recoverySalt = base64Encode(_crypto.newSalt());
      recoveryCode = _crypto.newRecoveryCode();
      final recoveryKek = await _crypto.deriveKek(
        password: _crypto.normalizeRecoveryCode(recoveryCode),
        salt: base64Decode(recoverySalt),
        params: _params,
      );
      recoveryEnvelope = await _crypto.encrypt(
        key: recoveryKek,
        plainText: vaultKey,
      );
    }

    final record = VaultRecord(
      version: 1,
      generation: 1,
      kdf: 'argon2id',
      memoryKib: _params.memoryKib,
      iterations: _params.iterations,
      parallelism: _params.parallelism,
      salt: base64Encode(salt),
      recoverySalt: recoverySalt,
      passwordEnvelope: passwordEnvelope,
      dataEnvelope: dataEnvelope,
      recoveryEnvelope: recoveryEnvelope,
      updatedAt: DateTime.now().toUtc(),
    );
    await _store.write(record);
    _record = record;
    _vaultKey = vaultKey;
    _data = data;
    _status = VaultStatus.unlocked;
    await _persistBackground();
    return recoveryCode;
  }

  Future<void> unlock(String password) async {
    final record = _requireRecord();
    final kek = await _crypto.deriveKek(
      password: password,
      salt: base64Decode(record.salt),
      params: _recordParams(record),
    );
    final vaultKey = await _crypto.decrypt(
      key: kek,
      envelope: record.passwordEnvelope,
    );
    final data = await _crypto.decryptData(
      vaultKey: vaultKey,
      envelope: record.dataEnvelope,
    );
    _vaultKey = vaultKey;
    _data = data;
    _status = VaultStatus.unlocked;
  }

  /// Creates a vault whose only user-held unlock path is a passkey. A random
  /// password envelope is kept internally so the existing vault format stays
  /// compatible; the random password is never shown or stored.
  Future<String?> createWithPasskey({
    required String credentialId,
    required String rpId,
    required String prfSalt,
    required List<int> secret,
    bool withRecovery = false,
  }) async {
    final randomPassword = generateBackupKey();
    try {
      final code = await create(
        password: randomPassword,
        withRecovery: withRecovery,
      );
      await addPasskey(
        credentialId: credentialId,
        rpId: rpId,
        prfSalt: prfSalt,
        secret: secret,
      );
      _record = _record!.copyWith(passkeyOnly: true);
      await _persist();
      return code;
    } on Object {
      await deleteVault();
      rethrow;
    }
  }

  Future<void> addPasskey({
    required String credentialId,
    required String rpId,
    required String prfSalt,
    required List<int> secret,
  }) async {
    final record = _requireUnlocked();
    final envelope = await _crypto.encrypt(key: secret, plainText: _vaultKey!);
    _record = record.copyWith(
      passkey: VaultPasskey(
        credentialId: credentialId,
        rpId: rpId,
        prfSalt: prfSalt,
        envelope: envelope,
      ),
    );
    await _persist();
  }

  Future<void> unlockWithPasskeySecret(List<int> secret) async {
    final record = _requireRecord();
    final passkey = record.passkey;
    if (passkey == null) {
      throw const VaultException(
        'No passkey is set up for this vault.',
        code: 'passkey_not_configured',
      );
    }
    final vaultKey = await _crypto.decrypt(
      key: secret,
      envelope: passkey.envelope,
    );
    final data = await _crypto.decryptData(
      vaultKey: vaultKey,
      envelope: record.dataEnvelope,
    );
    _vaultKey = vaultKey;
    _data = data;
    _status = VaultStatus.unlocked;
    await _persistBackground();
  }

  Future<void> removePasskey() async {
    final record = _requireUnlocked();
    if (record.passkeyOnly) {
      throw const VaultException(
        'This vault uses only a passkey. Set an account password or recovery '
        'code before removing the passkey.',
        code: 'passkey_only',
      );
    }
    _record = record.copyWith(clearPasskey: true);
    await _persist();
  }

  Future<void> unlockWithRecovery(String code) async {
    final record = _requireRecord();
    final envelope = record.recoveryEnvelope;
    if (envelope == null || record.recoverySalt.isEmpty) {
      throw const VaultException(
        'No recovery code is set up for this vault.',
        code: 'recovery_not_configured',
      );
    }
    final normalized = _crypto.normalizeRecoveryCode(code);
    final kek = await _crypto.deriveKek(
      password: normalized,
      salt: base64Decode(record.recoverySalt),
      params: _recordParams(record),
    );
    final vaultKey = await _crypto.decrypt(key: kek, envelope: envelope);
    final data = await _crypto.decryptData(
      vaultKey: vaultKey,
      envelope: record.dataEnvelope,
    );
    _vaultKey = vaultKey;
    _data = data;
    _status = VaultStatus.unlocked;
  }

  void lock() {
    _vaultKey = null;
    _data = null;
    _status = _record == null ? VaultStatus.uninitialized : VaultStatus.locked;
  }

  Future<void> changePassword(String newPassword) async {
    _validatePassword(newPassword);
    final record = _requireUnlocked();
    final key = _vaultKey!;
    final salt = _crypto.newSalt();
    final kek = await _crypto.deriveKek(
      password: newPassword,
      salt: salt,
      params: _recordParams(record),
    );
    final envelope = await _crypto.encrypt(key: kek, plainText: key);
    _record = record.copyWith(
      salt: base64Encode(salt),
      passwordEnvelope: envelope,
      passkeyOnly: false,
    );
    await _persist();
  }

  /// Creates or replaces the recovery envelope. Returns the new code once.
  Future<String> enableRecovery() async {
    final record = _requireUnlocked();
    final key = _vaultKey!;
    final salt = base64Encode(_crypto.newSalt());
    final code = _crypto.newRecoveryCode();
    final kek = await _crypto.deriveKek(
      password: _crypto.normalizeRecoveryCode(code),
      salt: base64Decode(salt),
      params: _recordParams(record),
    );
    final envelope = await _crypto.encrypt(key: kek, plainText: key);
    _record = record.copyWith(
      recoverySalt: salt,
      recoveryEnvelope: envelope,
      clearRecovery: false,
    );
    await _persist();
    return code;
  }

  Future<void> disableRecovery() async {
    final record = _requireUnlocked();
    _record = record.copyWith(clearRecovery: true);
    await _persist();
  }

  Future<void> setBackupKey(String repositoryId, String password) async {
    final record = _requireUnlocked();
    final data = (_data ?? const VaultData()).copyWith(
      backupKeys: {..._data!.backupKeys, repositoryId: password},
    );
    await _writeData(record, data);
  }

  Future<void> removeBackupKey(String repositoryId) async {
    final record = _requireUnlocked();
    final keys = {..._data!.backupKeys}..remove(repositoryId);
    await _writeData(record, _data!.copyWith(backupKeys: keys));
  }

  String? backupKey(String repositoryId) => _data?.backupKeys[repositoryId];

  /// A fresh random 256-bit restic password for a new backup location.
  String generateBackupKey() =>
      base64UrlEncode(_crypto.randomBytes(32)).replaceAll('=', '');

  Map<String, String> get backupKeys =>
      Map.unmodifiable(_data?.backupKeys ?? const {});

  Future<void> setSetting(String key, Object? value) async {
    final record = _requireUnlocked();
    final settings = {..._data!.settings};
    if (value == null) {
      settings.remove(key);
    } else {
      settings[key] = value;
    }
    await _writeData(record, _data!.copyWith(settings: settings));
  }

  Object? setting(String key) => _data?.settings[key];

  /// Installs a vault fetched from another device/server and unlocks it with a
  /// recovered vault key, then rewraps it under [newPassword].
  Future<void> adoptRecoveredVault({
    required VaultRecord record,
    required List<int> vaultKey,
    required String newPassword,
  }) async {
    _validatePassword(newPassword);
    final data = await _crypto.decryptData(
      vaultKey: vaultKey,
      envelope: record.dataEnvelope,
    );
    final salt = _crypto.newSalt();
    final kek = await _crypto.deriveKek(
      password: newPassword,
      salt: salt,
      params: _recordParams(record),
    );
    final envelope = await _crypto.encrypt(key: kek, plainText: vaultKey);
    final next = record.copyWith(
      salt: base64Encode(salt),
      passwordEnvelope: envelope,
      generation: record.generation + 1,
      updatedAt: DateTime.now().toUtc(),
    );
    await _store.write(next);
    _record = next;
    _vaultKey = vaultKey;
    _data = data;
    _status = VaultStatus.unlocked;
  }

  /// Installs a server-fetched vault but leaves it locked.
  Future<void> installRecord(VaultRecord record) async {
    await _store.write(record);
    _record = record;
    _data = null;
    _vaultKey = null;
    _status = VaultStatus.locked;
  }

  Future<void> deleteVault() async {
    await _store.delete();
    _record = null;
    _data = null;
    _vaultKey = null;
    _status = VaultStatus.uninitialized;
  }

  Future<void> _writeData(VaultRecord record, VaultData data) async {
    final envelope = await _crypto.encryptData(
      vaultKey: _vaultKey!,
      data: data,
    );
    _record = record.copyWith(dataEnvelope: envelope);
    _data = data;
    await _persist();
  }

  Future<void> _persist() async {
    final record = _record!;
    final next = record.copyWith(
      generation: record.generation + 1,
      updatedAt: DateTime.now().toUtc(),
    );
    await _store.write(next);
    _record = next;
  }

  VaultRecord _requireRecord() {
    final record = _record;
    if (record == null) {
      throw const VaultException(
        'No vault is set up on this device.',
        code: 'vault_uninitialized',
      );
    }
    return record;
  }

  VaultRecord _requireUnlocked() {
    final record = _requireRecord();
    if (_status != VaultStatus.unlocked || _vaultKey == null) {
      throw const VaultException(
        'Unlock your vault first.',
        code: 'vault_locked',
      );
    }
    return record;
  }

  VaultKdfParams _recordParams(VaultRecord record) => VaultKdfParams(
    memoryKib: record.memoryKib,
    iterations: record.iterations,
    parallelism: record.parallelism,
  );

  void _validatePassword(String password) {
    if (password.trim().length < 12) {
      throw const VaultException(
        'Use at least 12 characters for your account password.',
        code: 'password_too_short',
      );
    }
  }
}
