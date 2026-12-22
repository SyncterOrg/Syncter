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
    Future<Map<String, dynamic>> Function(
      String export,
      Map<String, dynamic> input,
    )?
    call,
  }) : _storage = storage ?? createSecureStorage(),
       _usesDeviceKey = deviceKey ?? usesDeviceKeyPlatform,
       _call = call ?? FFIBridge.vaultCall;

  static const _phoneKeyName = 'syncter_vault_key';

  final FlutterSecureStorage _storage;
  final bool _usesDeviceKey;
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
    final input = <String, dynamic>{};
    if (!usesDeviceKey) input['vaultKeyB64'] = await _newPhoneKey();
    final result = await _call('VaultCreateLocal', input);
    _check(result, 'VaultCreateLocal');
    return _recoveryKeyOf(result, 'VaultCreateLocal');
  }

  /// Opens a password-free vault: with the device key on desktop, with the
  /// stored key on phones.
  Future<void> open() async {
    if (usesDeviceKey) {
      final result = await _call('VaultOpenWithDeviceKey', const {});
      _check(result, 'VaultOpenWithDeviceKey');
      return;
    }
    final key = await _storage.read(key: _phoneKeyName);
    if (key == null || key.isEmpty) {
      throw const FfiException(
        'The vault key is missing on this device.',
        code: 'DEVICE_KEY_MISSING',
      );
    }
    final result = await _call('AccountOpenVault', {'vaultKeyB64': key});
    _check(result, 'AccountOpenVault');
  }

  /// Opens the vault with the recovery key on a device that lost its key, and
  /// stores a new key for this device.
  Future<void> reopenWithRecoveryKey(String recoveryKey) async {
    final input = <String, dynamic>{'recoveryKey': recoveryKey};
    if (!usesDeviceKey) input['newVaultKeyB64'] = await _newPhoneKey();
    final result = await _call('VaultReopenWithRecoveryKey', input);
    _check(result, 'VaultReopenWithRecoveryKey');
  }

  /// Converts a vault that still opens with an account password, once. Returns
  /// the new recovery key, shown once.
  Future<String> convertPasswordVault(String password) async {
    final input = <String, dynamic>{'accountPassword': password};
    if (!usesDeviceKey) input['newVaultKeyB64'] = await _newPhoneKey();
    final result = await _call('VaultConvertPasswordVault', input);
    _check(result, 'VaultConvertPasswordVault');
    return _recoveryKeyOf(result, 'VaultConvertPasswordVault');
  }

  /// Replaces the recovery key. Returns the new key, shown once.
  Future<String> renewRecoveryKey() async {
    final result = await _call('VaultRenewRecoveryKey', const {});
    _check(result, 'VaultRenewRecoveryKey');
    return _recoveryKeyOf(result, 'VaultRenewRecoveryKey');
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

  /// Makes a new phone key and stores it before the engine gets it. The
  /// engine never holds a key the app lost, so storage comes first.
  Future<String> _newPhoneKey() async {
    final bytes = List<int>.generate(32, (_) => _random.nextInt(256));
    final key = base64.encode(bytes);
    await _storage.write(key: _phoneKeyName, value: key);
    return key;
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
    required this.kind,
    required this.open,
    required this.deviceKeyPresent,
    this.recoveryKeyUnconfirmed,
    this.pendingRemovals,
  });

  factory EngineVaultStatus.fromJson(Map<String, dynamic> json) {
    return EngineVaultStatus(
      exists: json['exists'] == true,
      kind: (json['kind'] as String?) ?? '',
      open: json['open'] == true,
      deviceKeyPresent: json['deviceKeyPresent'] == true,
      recoveryKeyUnconfirmed: json['recoveryKeyUnconfirmed'] as bool?,
      pendingRemovals: (json['pendingRemovals'] as num?)?.toInt(),
    );
  }

  final bool exists;

  /// `passwordless`, `password`, `unreadable`, or '' when no vault exists.
  final String kind;
  final bool open;
  final bool deviceKeyPresent;
  final bool? recoveryKeyUnconfirmed;
  final int? pendingRemovals;

  bool get isPasswordVault => kind == 'password';
}
