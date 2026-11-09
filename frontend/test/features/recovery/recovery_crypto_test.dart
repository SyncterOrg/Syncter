import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/recovery/data/recovery_crypto.dart';

void main() {
  final x25519 = X25519();
  final hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
  final aes = AesGcm.with256bits();

  Future<List<int>> derive(SecretKey shared, String info) async {
    final key = await hkdf.deriveKey(
      secretKey: shared,
      info: utf8.encode(info),
    );
    return key.extractBytes();
  }

  test('escrow envelope round-trips through a simulated KMS', () async {
    final crypto = RecoveryCrypto();
    final kms = await x25519.newKeyPair();
    final kmsPublic = base64Encode((await kms.extractPublicKey()).bytes);
    final client = await crypto.newEphemeralKeyPair();
    final vaultKey = List<int>.generate(32, (index) => index);

    final envelope = await crypto.sealToKms(
      plaintext: vaultKey,
      kmsPublicKeyBase64: kmsPublic,
      ephemeralKeyPair: client,
    );

    // KMS opens the client envelope.
    final clientPublic = SimplePublicKey(
      base64Decode(envelope['ephemeralPublicKey']!),
      type: KeyPairType.x25519,
    );
    final clientShared = await x25519.sharedSecretKey(
      keyPair: kms,
      remotePublicKey: clientPublic,
    );
    final clientKey = await derive(clientShared, RecoveryCrypto.escrowInfo);
    final bytes = base64Decode(envelope['ciphertext']!);
    final opened = await aes.decrypt(
      SecretBox(
        bytes.sublist(0, bytes.length - 16),
        nonce: base64Decode(envelope['nonce']!),
        mac: Mac(bytes.sublist(bytes.length - 16)),
      ),
      secretKey: SecretKey(clientKey),
    );
    expect(opened, vaultKey);

    // KMS seals the key back to the client's ephemeral public key.
    final kmsPublicKey = await kms.extractPublicKey();
    final returnShared = await x25519.sharedSecretKey(
      keyPair: kms,
      remotePublicKey: SimplePublicKey(
        base64Decode(envelope['ephemeralPublicKey']!),
        type: KeyPairType.x25519,
      ),
    );
    final returnKey = await derive(returnShared, RecoveryCrypto.returnInfo);
    final nonce = aes.newNonce();
    final sealed = await aes.encrypt(
      opened,
      secretKey: SecretKey(returnKey),
      nonce: nonce,
    );
    final response = {
      'ephemeralPublicKey': base64Encode(kmsPublicKey.bytes),
      'nonce': base64Encode(nonce),
      'ciphertext': base64Encode([...sealed.cipherText, ...sealed.mac.bytes]),
    };

    final recovered = await crypto.openFromKms(
      envelope: response,
      ephemeralKeyPair: client,
    );
    expect(recovered, vaultKey);
  });
}
