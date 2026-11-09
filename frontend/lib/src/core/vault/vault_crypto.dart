import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:crypto/crypto.dart';

import 'vault_models.dart';

class VaultCrypto {
  VaultCrypto({AesGcm? aead}) : _aead = aead ?? AesGcm.with256bits();

  final AesGcm _aead;

  static final _random = Random.secure();
  static const _crockford = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';

  List<int> randomBytes(int length) =>
      List<int>.generate(length, (_) => _random.nextInt(256));

  List<int> newSalt() => randomBytes(16);

  List<int> newVaultKey() => randomBytes(32);

  Future<List<int>> deriveKek({
    required String password,
    required List<int> salt,
    required VaultKdfParams params,
  }) async {
    final argon2 = Argon2id(
      memory: params.memoryKib,
      iterations: params.iterations,
      parallelism: params.parallelism,
      hashLength: 32,
    );
    final key = await argon2.deriveKeyFromPassword(
      password: password,
      nonce: salt,
    );
    return key.extractBytes();
  }

  Future<VaultEnvelope> encrypt({
    required List<int> key,
    required List<int> plainText,
    List<int>? nonce,
  }) async {
    final secretBox = await _aead.encrypt(
      plainText,
      secretKey: SecretKey(key),
      nonce: nonce ?? _aead.newNonce(),
    );
    return VaultEnvelope(
      nonce: base64Encode(secretBox.nonce),
      cipherText: base64Encode(secretBox.cipherText),
      mac: base64Encode(secretBox.mac.bytes),
    );
  }

  Future<List<int>> decrypt({
    required List<int> key,
    required VaultEnvelope envelope,
  }) async {
    try {
      return await _aead.decrypt(
        SecretBox(
          base64Decode(envelope.cipherText),
          nonce: base64Decode(envelope.nonce),
          mac: Mac(base64Decode(envelope.mac)),
        ),
        secretKey: SecretKey(key),
      );
    } on SecretBoxAuthenticationError {
      throw const VaultException(
        'That password or recovery code is incorrect.',
        code: 'vault_bad_credentials',
      );
    } catch (error) {
      throw VaultException(
        'Could not read the encrypted vault.',
        code: 'vault_corrupt',
      );
    }
  }

  Future<VaultData> decryptData({
    required List<int> vaultKey,
    required VaultEnvelope envelope,
  }) async {
    final clear = await decrypt(key: vaultKey, envelope: envelope);
    final map = jsonDecode(utf8.decode(clear)) as Map<String, dynamic>;
    return VaultData.fromJson(map);
  }

  Future<VaultEnvelope> encryptData({
    required List<int> vaultKey,
    required VaultData data,
  }) =>
      encrypt(key: vaultKey, plainText: utf8.encode(jsonEncode(data.toJson())));

  /// A 32-character Crockford code + 4-character checksum, grouped by 4.
  String newRecoveryCode() {
    final raw = _encodeCrockford(randomBytes(20));
    final checksum = _encodeCrockford(sha256.convert(raw.codeUnits).bytes)
        .substring(0, 4);
    final code = '$raw$checksum';
    return _formatCode(code);
  }

  /// Accepts dashes/spaces, lower case and common Crockford substitutions.
  String normalizeRecoveryCode(String input) {
    var normalized = input.toUpperCase().replaceAll(RegExp(r'[\s-]'), '');
    normalized = normalized
        .replaceAll('O', '0')
        .replaceAll('I', '1')
        .replaceAll('L', '1')
        .replaceAll('U', 'V');
    if (!RegExp(r'^[0-9A-HJKMNP-TV-Z]{36}$').hasMatch(normalized)) {
      throw const VaultException(
        'That recovery code is not valid.',
        code: 'recovery_bad_code',
      );
    }
    final raw = normalized.substring(0, 32);
    final checksum = normalized.substring(32);
    final expected = _encodeCrockford(sha256.convert(raw.codeUnits).bytes)
        .substring(0, 4);
    if (checksum != expected) {
      throw const VaultException(
        'That recovery code is not valid.',
        code: 'recovery_bad_checksum',
      );
    }
    return _formatCode(normalized);
  }

  String _formatCode(String code) {
    final groups = <String>[];
    for (var i = 0; i < code.length; i += 4) {
      groups.add(code.substring(i, min(i + 4, code.length)));
    }
    return groups.join('-');
  }

  String _encodeCrockford(List<int> bytes) {
    final buffer = StringBuffer();
    var value = 0;
    var bits = 0;
    for (final byte in bytes) {
      value = (value << 8) | byte;
      bits += 8;
      while (bits >= 5) {
        bits -= 5;
        buffer.write(_crockford[(value >> bits) & 31]);
      }
    }
    if (bits > 0) {
      buffer.write(_crockford[(value << (5 - bits)) & 31]);
    }
    return buffer.toString();
  }
}
