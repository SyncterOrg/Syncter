import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/vault/vault_models.dart';
import 'package:syncter/src/core/vault/vault_service.dart';
import 'package:syncter/src/core/vault/vault_store.dart';
import 'package:syncter/src/features/recovery/data/recovery_api.dart';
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

  test('enroll, request, verify and complete recover the vault key', () async {
    final vault = VaultService(
      store: MemoryVaultStore(),
      params: VaultKdfParams.test,
    );
    await vault.init();
    await vault.create(password: 'correct horse battery staple');
    await vault.setBackupKey('repo-1', 'repo-key');
    final record = vault.currentRecord!;
    final vaultKey = vault.vaultKeyBytes!;

    final kms = await x25519.newKeyPair();
    final kmsPublic = base64Encode((await kms.extractPublicKey()).bytes);
    String? enrolledBlob;
    int? enrolledDelay;

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final response = request.response;
      response.headers.contentType = ContentType.json;
      final path = request.uri.path;
      if (request.method == 'GET' && path == '/api/v1/vault') {
        response.write(
          jsonEncode({
            'vault': record.toJson(),
            'generation': record.generation,
          }),
        );
      } else if (request.method == 'PUT' && path == '/api/v1/vault') {
        await utf8.decoder.bind(request).join();
        response.write(jsonEncode({'success': true, 'generation': 2}));
      } else if (path == '/api/v1/recovery/kms/public-key') {
        response.write(jsonEncode({'publicKey': kmsPublic}));
      } else if (path == '/api/v1/recovery/enroll') {
        final body = jsonDecode(
          await utf8.decoder.bind(request).join(),
        ) as Map<String, dynamic>;
        enrolledBlob = body['escrowBlob'] as String;
        enrolledDelay = body['delayHours'] as int;
        response.write(jsonEncode({'enrolled': true}));
      } else if (path == '/api/v1/recovery/request') {
        await utf8.decoder.bind(request).join();
        response.statusCode = 202;
        response.write(
          jsonEncode({
            'message': 'If Cloud Recovery is enabled, we sent a code.',
            'requestId': 'req-1',
            'requestToken': 'token-1',
            'status': 'requested',
          }),
        );
      } else if (path == '/api/v1/recovery/verify-otp') {
        final body = jsonDecode(
          await utf8.decoder.bind(request).join(),
        ) as Map<String, dynamic>;
        expect(body['otp'], '12345678');
        response.write(
          jsonEncode({
            'status': 'waiting',
            'executeAfter': DateTime.now()
                .add(const Duration(hours: 24))
                .toUtc()
                .toIso8601String(),
          }),
        );
      } else if (path == '/api/v1/recovery/request/req-1/status') {
        response.write(
          jsonEncode({
            'status': 'waiting',
            'canComplete': true,
            'executeAfter': DateTime.now()
                .add(const Duration(hours: 24))
                .toUtc()
                .toIso8601String(),
          }),
        );
      } else if (path == '/api/v1/recovery/complete') {
        final body = jsonDecode(
          await utf8.decoder.bind(request).join(),
        ) as Map<String, dynamic>;
        expect(enrolledBlob, isNotNull);
        final envelope = jsonDecode(enrolledBlob!) as Map<String, dynamic>;

        // KMS opens the enrollment envelope.
        final clientEphemeral = SimplePublicKey(
          base64Decode(envelope['ephemeralPublicKey'] as String),
          type: KeyPairType.x25519,
        );
        final shared = await x25519.sharedSecretKey(
          keyPair: kms,
          remotePublicKey: clientEphemeral,
        );
        final key = await derive(shared, RecoveryCrypto.escrowInfo);
        final raw = base64Decode(envelope['ciphertext'] as String);
        final opened = await aes.decrypt(
          SecretBox(
            raw.sublist(0, raw.length - 16),
            nonce: base64Decode(envelope['nonce'] as String),
            mac: Mac(raw.sublist(raw.length - 16)),
          ),
          secretKey: SecretKey(key),
        );

        // KMS seals the key to the client's completion key.
        final completionPub = SimplePublicKey(
          base64Decode(body['clientEphemeralPublicKey'] as String),
          type: KeyPairType.x25519,
        );
        final returnShared = await x25519.sharedSecretKey(
          keyPair: kms,
          remotePublicKey: completionPub,
        );
        final returnKey = await derive(returnShared, RecoveryCrypto.returnInfo);
        final nonce = aes.newNonce();
        final sealed = await aes.encrypt(
          opened,
          secretKey: SecretKey(returnKey),
          nonce: nonce,
        );
        final kmsPub = await kms.extractPublicKey();
        response.write(
          jsonEncode({
            'status': 'completed',
            'escrowEnvelope': jsonEncode({
              'ephemeralPublicKey': base64Encode(kmsPub.bytes),
              'nonce': base64Encode(nonce),
              'ciphertext': base64Encode([
                ...sealed.cipherText,
                ...sealed.mac.bytes,
              ]),
            }),
            'completedAt': DateTime.now().toUtc().toIso8601String(),
          }),
        );
      } else {
        response.statusCode = 404;
        response.write(jsonEncode({'error': 'not found'}));
      }
      await response.close();
    });
    addTearDown(() => server.close(force: true));

    final baseUrl = 'http://${server.address.host}:${server.port}';
    final api = RecoveryApi(
      baseUrl: baseUrl,
      tokenProvider: () async => 'session-token',
    );

    await api.enroll(vaultKey: vaultKey, delayHours: 24, record: record);
    expect(enrolledDelay, 24);

    final issued = await api.request('alex@example.com');
    expect(issued.requestId, 'req-1');
    expect(issued.requestToken, 'token-1');

    final verified = await api.verifyOtp(
      requestId: issued.requestId!,
      requestToken: issued.requestToken!,
      otp: '12345678',
      deviceId: 'device-1',
    );
    expect(verified.status, 'waiting');

    final status = await api.requestStatus(
      requestId: issued.requestId!,
      requestToken: issued.requestToken!,
    );
    expect(status.canComplete, isTrue);

    final recovered = await api.complete(
      requestId: issued.requestId!,
      requestToken: issued.requestToken!,
    );
    expect(recovered.record.generation, record.generation);
    expect(recovered.vaultKey, vaultKey);
  });
}
