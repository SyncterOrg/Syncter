import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// Client half of the Cloud Recovery escrow protocol.
///
/// Envelope format (base64 fields):
/// `{ "ephemeralPublicKey": ..., "nonce": ..., "ciphertext": cipher||tag }`
/// X25519 ECDH -> HKDF-SHA256 -> AES-256-GCM.
class RecoveryCrypto {
  RecoveryCrypto({AesGcm? aead}) : _aead = aead ?? AesGcm.with256bits();

  final AesGcm _aead;
  final X25519 _x25519 = X25519();
  final Hkdf _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);

  static const escrowInfo = 'syncter-recovery-escrow-v1';
  static const returnInfo = 'syncter-recovery-return-v1';

  Future<SimpleKeyPair> newEphemeralKeyPair() => _x25519.newKeyPair();

  Future<String> publicKeyBase64(SimpleKeyPair keyPair) async {
    final publicKey = await keyPair.extractPublicKey();
    return base64Encode(publicKey.bytes);
  }

  Future<Map<String, String>> sealToKms({
    required List<int> plaintext,
    required String kmsPublicKeyBase64,
    required SimpleKeyPair ephemeralKeyPair,
  }) async {
    final shared = await _x25519.sharedSecretKey(
      keyPair: ephemeralKeyPair,
      remotePublicKey: SimplePublicKey(
        base64Decode(kmsPublicKeyBase64),
        type: KeyPairType.x25519,
      ),
    );
    final key = await _derive(shared, escrowInfo);
    final nonce = _aead.newNonce();
    final box = await _aead.encrypt(
      plaintext,
      secretKey: SecretKey(key),
      nonce: nonce,
    );
    return {
      'ephemeralPublicKey': await publicKeyBase64(ephemeralKeyPair),
      'nonce': base64Encode(nonce),
      'ciphertext': base64Encode([...box.cipherText, ...box.mac.bytes]),
    };
  }

  /// Opens the response sealed by the KMS to [ephemeralKeyPair].
  Future<List<int>> openFromKms({
    required Map<String, dynamic> envelope,
    required SimpleKeyPair ephemeralKeyPair,
  }) async {
    final shared = await _x25519.sharedSecretKey(
      keyPair: ephemeralKeyPair,
      remotePublicKey: SimplePublicKey(
        base64Decode(envelope['ephemeralPublicKey'] as String),
        type: KeyPairType.x25519,
      ),
    );
    final key = await _derive(shared, returnInfo);
    final bytes = base64Decode(envelope['ciphertext'] as String);
    if (bytes.length < 16) {
      throw const FormatException('Recovery ciphertext is too short');
    }
    final cipher = bytes.sublist(0, bytes.length - 16);
    final mac = bytes.sublist(bytes.length - 16);
    return _aead.decrypt(
      SecretBox(
        cipher,
        nonce: base64Decode(envelope['nonce'] as String),
        mac: Mac(mac),
      ),
      secretKey: SecretKey(key),
    );
  }

  Future<Uint8List> _derive(SecretKey shared, String info) async {
    final derived = await _hkdf.deriveKey(
      secretKey: shared,
      info: utf8.encode(info),
    );
    return Uint8List.fromList(await derived.extractBytes());
  }
}
