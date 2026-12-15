import 'dart:convert';

import 'background_vault_store.dart';
import 'vault_crypto.dart';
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
    final code = await _store.locked(() async {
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
      if (await _store.read() != null) {
        // Another process created a vault while this one was working.
        throw const VaultException(
          'A vault already exists on this device.',
          code: 'vault_exists',
        );
      }
      await _store.write(record);
      _record = record;
      _vaultKey = vaultKey;
      _data = data;
      _status = VaultStatus.unlocked;
      return recoveryCode;
    });
    await _persistBackground();
    return code;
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
    // Outside the try: a vault_exists failure means another process made a
    // vault, which must not be deleted here.
    final code = await create(
      password: randomPassword,
      withRecovery: withRecovery,
    );
    try {
      await addPasskey(
        credentialId: credentialId,
        rpId: rpId,
        prfSalt: prfSalt,
        secret: secret,
      );
      await _mutate(record: (r) => r.copyWith(passkeyOnly: true));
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
    _requireUnlocked();
    final envelope = await _crypto.encrypt(key: secret, plainText: _vaultKey!);
    await _mutate(
      record: (r) => r.copyWith(
        passkey: VaultPasskey(
          credentialId: credentialId,
          rpId: rpId,
          prfSalt: prfSalt,
          envelope: envelope,
        ),
      ),
    );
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
        'This vault uses only a passkey. Set a Syncter password or recovery '
        'code before removing the passkey.',
        code: 'passkey_only',
      );
    }
    await _mutate(record: (r) => r.copyWith(clearPasskey: true));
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
    await _mutate(
      record: (r) => r.copyWith(
        salt: base64Encode(salt),
        passwordEnvelope: envelope,
        passkeyOnly: false,
      ),
    );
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
    await _mutate(
      record: (r) => r.copyWith(
        recoverySalt: salt,
        recoveryEnvelope: envelope,
        clearRecovery: false,
      ),
    );
    return code;
  }

  Future<void> disableRecovery() async {
    _requireUnlocked();
    await _mutate(record: (r) => r.copyWith(clearRecovery: true));
  }

  Future<void> setBackupKey(String repositoryId, String password) async {
    _requireUnlocked();
    await _mutate(
      data: (d) =>
          d.copyWith(backupKeys: {...d.backupKeys, repositoryId: password}),
    );
  }

  Future<void> removeBackupKey(String repositoryId) async {
    _requireUnlocked();
    await _mutate(
      data: (d) =>
          d.copyWith(backupKeys: {...d.backupKeys}..remove(repositoryId)),
    );
  }

  String? backupKey(String repositoryId) => _data?.backupKeys[repositoryId];

  /// A fresh random 256-bit restic password for a new backup location.
  String generateBackupKey() =>
      base64UrlEncode(_crypto.randomBytes(32)).replaceAll('=', '');

  Map<String, String> get backupKeys =>
      Map.unmodifiable(_data?.backupKeys ?? const {});

  Future<void> setSetting(String key, Object? value) async {
    _requireUnlocked();
    await _mutate(
      data: (d) {
        final settings = {...d.settings};
        if (value == null) {
          settings.remove(key);
        } else {
          settings[key] = value;
        }
        return d.copyWith(settings: settings);
      },
    );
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
    await _store.locked(() => _store.write(next));
    _record = next;
    _vaultKey = vaultKey;
    _data = data;
    _status = VaultStatus.unlocked;
  }

  /// Installs a server-fetched vault but leaves it locked.
  Future<void> installRecord(VaultRecord record) async {
    await _store.locked(() => _store.write(record));
    _record = record;
    _data = null;
    _vaultKey = null;
    _status = VaultStatus.locked;
  }

  Future<void> deleteVault() async {
    await _store.locked(() => _store.delete());
    _record = null;
    _data = null;
    _vaultKey = null;
    _status = VaultStatus.uninitialized;
  }

  /// Applies a change on top of the newest record on disk. The syncter CLI may
  /// have written the vault since this process read it; its changes are kept.
  Future<void> _mutate({
    VaultRecord Function(VaultRecord record)? record,
    VaultData Function(VaultData data)? data,
  }) {
    return _store.locked(() async {
      await _rebase();
      var next = _requireUnlocked();
      var nextData = _data ?? const VaultData();
      if (record != null) next = record(next);
      if (data != null) {
        nextData = data(nextData);
        next = next.copyWith(
          dataEnvelope: await _crypto.encryptData(
            vaultKey: _vaultKey!,
            data: nextData,
          ),
        );
      }
      next = next.copyWith(
        generation: next.generation + 1,
        updatedAt: DateTime.now().toUtc(),
      );
      await _store.write(next);
      _record = next;
      _data = nextData;
    });
  }

  /// Adopts the record on disk when another process wrote a newer one.
  Future<void> _rebase() async {
    final disk = await _store.read();
    // A replacement vault can start at the same generation; its data
    // envelope still has a different nonce.
    if (disk == null ||
        (disk.generation == _record?.generation &&
            disk.dataEnvelope.nonce == _record?.dataEnvelope.nonce)) {
      return;
    }
    if (!isUnlocked || _vaultKey == null) {
      // The CLI may have created the vault this process had not seen.
      _record = disk;
      _status = VaultStatus.locked;
      return;
    }
    final VaultData data;
    try {
      data = await _crypto.decryptData(
        vaultKey: _vaultKey!,
        envelope: disk.dataEnvelope,
      );
    } on Object {
      // A different vault replaced this one; its key is not ours.
      _record = disk;
      lock();
      throw const VaultException(
        'The vault was replaced on disk. Unlock it again.',
        code: 'vault_replaced',
      );
    }
    _record = disk;
    _data = data;
  }

  /// Re-reads the vault after another process (the syncter CLI) changed it.
  /// Returns true when the in-memory vault changed. A replaced vault is locked.
  Future<bool> reloadFromDisk() {
    return _store.locked(() async {
      final before = _record;
      try {
        await _rebase();
      } on VaultException {
        return true;
      }
      return !identical(_record, before);
    });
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
        'Use at least 12 characters for your Syncter password.',
        code: 'password_too_short',
      );
    }
  }
}
