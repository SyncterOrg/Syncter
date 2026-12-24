import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../ffi/bridge_platform.dart';
import '../ffi/repository.dart' show FfiException;
import 'secure_storage.dart';

/// The local vault, held by the engine. The engine keeps every backup key and
/// storage login inside it. The app only opens the vault and asks for its
/// recovery key.
///
/// Desktop keeps the vault key in the engine's device key store, so the app
/// passes nothing. Phones keep the key in their secure storage and pass it in.
class EngineVault {
  EngineVault({
    FlutterSecureStorage? storage,
    bool? deviceKey,
    bool? iPhone,
    Future<Map<String, dynamic>> Function(
      String export,
      Map<String, dynamic> input,
    )?
    call,
  }) : _storage = storage ?? createSecureStorage(keyring: _keyring),
       _usesDeviceKey = deviceKey ?? usesDeviceKeyPlatform,
       _isIPhone =
           iPhone ?? (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS),
       _call = call ?? FFIBridge.vaultCall;

  static const _phoneKeyName = 'syncter_vault_key';

  /// A new phone key waits here until the engine has sealed the vault with it.
  static const _nextPhoneKeyName = 'syncter_vault_key_next';

  /// Set once the main key has [_keyring]'s access level.
  static const _phoneKeyLevelName = 'syncter_vault_key_level';

  /// Backups also run while the iPhone is locked, so its key must be readable from
  /// the first unlock after a restart on. It still moves to a new iPhone.
  static const _keyring = FlutterSecureStorage(
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  );

  final FlutterSecureStorage _storage;
  final bool _usesDeviceKey;
  final bool _isIPhone;
  final Future<Map<String, dynamic>> Function(
    String export,
    Map<String, dynamic> input,
  )
  _call;

  /// Whether this platform keeps the vault key in the engine's device key
  /// store (desktop). Tests pass `deviceKey` instead.
  static bool get usesDeviceKeyPlatform =>
      !kIsWeb && (Platform.isMacOS || Platform.isWindows || Platform.isLinux);

  bool get usesDeviceKey => _usesDeviceKey;

  Future<EngineVaultStatus> status() async {
    final result = await _call('VaultStatus', const {});
    _check(result, 'VaultStatus');
    return EngineVaultStatus.fromJson(result['data'] as Map<String, dynamic>);
  }

  /// Makes the vault silently and returns its recovery key, which is shown
  /// once.
  Future<String> createVault() async {
    final result = await _sealWithNewKey('VaultCreateLocal', 'vaultKeyB64', {});
    return _recoveryKeyOf(result, 'VaultCreateLocal');
  }

  /// Opens the vault: with the device key on desktop, with the stored key on
  /// phones.
  Future<void> open() async {
    if (usesDeviceKey) {
      final result = await _call('VaultOpenWithDeviceKey', const {});
      _check(result, 'VaultOpenWithDeviceKey');
      return;
    }
    final key = await _storage.read(key: _phoneKeyName);
    final next = await _storage.read(key: _nextPhoneKeyName);
    FfiException? refused;
    for (final candidate in [key, next]) {
      if (candidate == null || candidate.isEmpty) continue;
      final result = await _call('AccountOpenVault', {
        'vaultKeyB64': candidate,
      });
      try {
        _check(result, 'AccountOpenVault');
      } on FfiException catch (error) {
        refused ??= error;
        continue;
      }
      // The app stopped between the new seal and the move: finish the move.
      if (candidate != key) await _keepNextPhoneKey(candidate);
      if (next == null || next == candidate) await _allowWhileLocked(candidate);
      return;
    }
    throw refused ??
        const FfiException(
          'The vault key is missing on this device.',
          code: 'DEVICE_KEY_MISSING',
        );
  }

  /// Opens the vault with the recovery key on a device that lost its key, and
  /// stores a new key for this device.
  Future<void> reopenWithRecoveryKey(String recoveryKey) async {
    await _sealWithNewKey('VaultReopenWithRecoveryKey', 'newVaultKeyB64', {
      'recoveryKey': recoveryKey,
    });
  }

  /// Replaces the recovery key. Returns the new key, shown once.
  Future<String> renewRecoveryKey() async {
    final result = await _call('VaultRenewRecoveryKey', const {});
    _check(result, 'VaultRenewRecoveryKey');
    return _recoveryKeyOf(result, 'VaultRenewRecoveryKey');
  }

  /// Whether the local recovery key still opens this device's backups. It
  /// stops when the account's recovery key takes over.
  Future<bool> localRecoveryKeyWorks() async {
    final result = await _call('KeyStoreLocalRecoveryKeyStatus', const {});
    _check(result, 'KeyStoreLocalRecoveryKeyStatus');
    final data = result['data'] as Map<String, dynamic>? ?? const {};
    return data['working'] == true;
  }

  /// Renames a vault that does not open here, so a new one can be made. Nothing
  /// is deleted: a phone keeps the old key next to it, under a dated name.
  Future<void> setAside() async {
    const names = [_phoneKeyName, _nextPhoneKeyName];
    if (!usesDeviceKey) {
      final stamp = DateTime.now().millisecondsSinceEpoch;
      for (final name in names) {
        final key = await _storage.read(key: name);
        if (key == null || key.isEmpty) continue;
        await _storage.write(key: '$name.$stamp.old', value: key);
      }
    }
    final result = await _call('VaultSetAside', const {});
    _check(result, 'VaultSetAside');
    if (usesDeviceKey) return;
    for (final name in names) {
      await _storage.write(key: name, value: null);
    }
  }

  /// Records that the person saved the recovery key they were shown.
  Future<void> confirmRecoveryKeySaved() async {
    final result = await _call('VaultConfirmRecoveryKeySaved', const {});
    _check(result, 'VaultConfirmRecoveryKeySaved');
  }

  /// Retries the old recovery key removals left from an earlier change.
  Future<int> finishRecoveryKeyRemovals() async {
    final result = await _call('VaultFinishRecoveryKeyRemovals', const {});
    _check(result, 'VaultFinishRecoveryKeyRemovals');
    final data = result['data'] as Map<String, dynamic>? ?? const {};
    return (data['pendingRemovals'] as num?)?.toInt() ?? 0;
  }

  /// Brings the copy up to date that the phone's own backup includes. A computer
  /// has none. A failure leaves the last copy, and the next pause tries again.
  Future<void> writePhoneCopy() async {
    if (kIsWeb || usesDeviceKey) return;
    try {
      _check(await _call('PhoneCopyWrite', const {}), 'PhoneCopyWrite');
    } on Object catch (error) {
      debugPrint('[EngineVault] phone copy not written: ${error.runtimeType}');
    }
  }

  /// Runs [export], which seals the vault with a new key. On a phone the new key
  /// is stored first, beside the one in use: a refused call (a wrong recovery
  /// key, a vault that exists) must not cost the phone the key that still opens
  /// the vault. It takes the main place only after the engine accepted it.
  Future<Map<String, dynamic>> _sealWithNewKey(
    String export,
    String keyField,
    Map<String, dynamic> input,
  ) async {
    if (usesDeviceKey) {
      final result = await _call(export, input);
      _check(result, export);
      return result;
    }
    // A key already waiting may be the one the vault has now, so it is used
    // again and never replaced.
    var key = await _storage.read(key: _nextPhoneKeyName);
    if (key == null || key.isEmpty) {
      key = base64.encode(List<int>.generate(32, (_) => _random.nextInt(256)));
      await _storage.write(key: _nextPhoneKeyName, value: key);
    }
    final result = await _call(export, {...input, keyField: key});
    _check(result, export);
    await _keepNextPhoneKey(key);
    return result;
  }

  /// Moves the waiting phone key to the main place. A failure is not one for the
  /// person: the vault is open, and [open] finds the key where it waits.
  Future<bool> _keepNextPhoneKey(String key) async {
    try {
      await _storage.write(key: _phoneKeyName, value: key);
      await _storage.write(key: _nextPhoneKeyName, value: null);
      return true;
    } on Object catch (error) {
      debugPrint('[EngineVault] new key not moved: ${error.runtimeType}');
      return false;
    }
  }

  /// Stores a key of an earlier version again, which only an unlocked iPhone could
  /// read. Changing the level deletes the item first, so the key waits in the next
  /// place meanwhile.
  Future<void> _allowWhileLocked(String key) async {
    if (!_isIPhone) return;
    try {
      if (await _storage.read(key: _phoneKeyLevelName) != null) return;
      await _storage.write(key: _nextPhoneKeyName, value: key);
      if (!await _keepNextPhoneKey(key)) return;
      await _storage.write(key: _phoneKeyLevelName, value: 'first_unlock');
    } on Object catch (error) {
      debugPrint('[EngineVault] key level not changed: ${error.runtimeType}');
    }
  }

  static final Random _random = Random.secure();

  static String _recoveryKeyOf(Map<String, dynamic> result, String operation) {
    final data = result['data'] as Map<String, dynamic>? ?? const {};
    final key = data['recoveryKey'] as String?;
    if (key == null || key.isEmpty) {
      throw FfiException(
        'The recovery key could not be created.',
        code: 'RECOVERY_KEY_MISSING',
      );
    }
    return key;
  }

  static void _check(Map<String, dynamic> result, String operation) {
    if (result['success'] == true) return;
    final raw = (result['error'] as String?)?.trim();
    throw FfiException(
      raw == null || raw.isEmpty ? 'Vault $operation failed.' : raw,
      code: result['code'] as String?,
    );
  }
}

/// What the engine reports about the local vault. Recovery and pending fields
/// are null while the vault is not open.
class EngineVaultStatus {
  const EngineVaultStatus({
    required this.exists,
    required this.open,
    required this.deviceKeyPresent,
    this.recoveryKeyUnconfirmed,
    this.pendingRemovals,
  });

  factory EngineVaultStatus.fromJson(Map<String, dynamic> json) {
    return EngineVaultStatus(
      exists: json['exists'] == true,
      open: json['open'] == true,
      deviceKeyPresent: json['deviceKeyPresent'] == true,
      recoveryKeyUnconfirmed: json['recoveryKeyUnconfirmed'] as bool?,
      pendingRemovals: (json['pendingRemovals'] as num?)?.toInt(),
    );
  }

  final bool exists;
  final bool open;
  final bool deviceKeyPresent;
  final bool? recoveryKeyUnconfirmed;
  final int? pendingRemovals;
}
