import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'vault_models.dart';

/// Opt-in background access to the vault's backup keys.
///
/// The wrapping key is generated randomly and stored in the platform
/// Keychain/Keystore. The vault data is stored encrypted under that key. This is
/// intentionally separate from the password-derived vault key: disabling it
/// removes background access without changing the vault.
class BackgroundVaultStore {
  BackgroundVaultStore({FlutterSecureStorage? storage})
    : _storage =
          storage ??
          const FlutterSecureStorage(
            iOptions: IOSOptions(
              accessibility: KeychainAccessibility.first_unlock_this_device,
            ),
            aOptions: AndroidOptions(),
          );

  static const _keyStorageKey = 'syncter_background_vault_key';
  static const _dataStorageKey = 'syncter_background_vault_data';

  final FlutterSecureStorage _storage;
  final _aead = AesGcm.with256bits();

  Future<bool> isEnabled() async {
    final value = await _storage.read(key: _keyStorageKey);
    return value != null && value.isNotEmpty;
  }

  Future<void> enable(VaultData data) async {
    final key = List<int>.generate(32, (_) => Random.secure().nextInt(256));
    await _storage.write(key: _keyStorageKey, value: base64Encode(key));
    await save(data);
  }

  Future<void> save(VaultData data) async {
    final encoded = await _storage.read(key: _keyStorageKey);
    if (encoded == null || encoded.isEmpty) return;
    final key = SecretKey(base64Decode(encoded));
    final box = await _aead.encrypt(
      utf8.encode(jsonEncode(data.toJson())),
      secretKey: key,
    );
    await _storage.write(
      key: _dataStorageKey,
      value: jsonEncode({
        'nonce': base64Encode(box.nonce),
        'cipher': base64Encode(box.cipherText),
        'mac': base64Encode(box.mac.bytes),
      }),
    );
  }

  Future<VaultData?> load() async {
    final encodedKey = await _storage.read(key: _keyStorageKey);
    final encodedData = await _storage.read(key: _dataStorageKey);
    if (encodedKey == null || encodedData == null) return null;
    try {
      final map = jsonDecode(encodedData) as Map<String, dynamic>;
      final box = SecretBox(
        base64Decode(map['cipher'] as String),
        nonce: base64Decode(map['nonce'] as String),
        mac: Mac(base64Decode(map['mac'] as String)),
      );
      final clear = await _aead.decrypt(
        box,
        secretKey: SecretKey(base64Decode(encodedKey)),
      );
      final decoded = jsonDecode(utf8.decode(clear));
      if (decoded is! Map) return null;
      return VaultData.fromJson(Map<String, dynamic>.from(decoded));
    } catch (_) {
      return null;
    }
  }

  Future<void> disable() async {
    await _storage.delete(key: _dataStorageKey);
    await _storage.delete(key: _keyStorageKey);
  }
}
