import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/vault/vault_crypto.dart';
import 'package:syncter/src/core/vault/vault_models.dart';
import 'package:syncter/src/core/vault/vault_service.dart';
import 'package:syncter/src/core/vault/vault_store.dart';

void main() {
  late MemoryVaultStore store;
  late VaultService vault;

  setUp(() async {
    store = MemoryVaultStore();
    vault = VaultService(store: store, params: VaultKdfParams.test);
    await vault.init();
  });

  test('creates, locks and unlocks with password', () async {
    await vault.create(password: 'correct horse battery staple');
    expect(vault.status, VaultStatus.unlocked);
    expect(vault.backupKeys, isEmpty);

    await vault.setBackupKey('repo-1', 'random-repo-key');
    expect(vault.backupKey('repo-1'), 'random-repo-key');

    vault.lock();
    expect(vault.status, VaultStatus.locked);
    await vault.unlock('correct horse battery staple');
    expect(vault.backupKey('repo-1'), 'random-repo-key');
  });

  test('wrong password fails without changing state', () async {
    await vault.create(password: 'correct horse battery staple');
    vault.lock();
    expect(
      () => vault.unlock('wrong password'),
      throwsA(isA<VaultException>()),
    );
    expect(vault.status, VaultStatus.locked);
  });

  test('optional recovery code restores access', () async {
    final code = await vault.create(
      password: 'correct horse battery staple',
      withRecovery: true,
    );
    expect(code, isNotNull);
    expect(vault.hasRecovery, isTrue);
    await vault.setBackupKey('repo-1', 'random-repo-key');

    vault.lock();
    await vault.unlockWithRecovery(code!);
    expect(vault.backupKey('repo-1'), 'random-repo-key');
  });

  test('no recovery code is valid and unlock still works', () async {
    await vault.create(password: 'correct horse battery staple');
    expect(vault.hasRecovery, isFalse);
    vault.lock();
    await vault.unlock('correct horse battery staple');
    expect(vault.isUnlocked, isTrue);
  });

  test('recovery code normalizes case, spaces and dashes', () async {
    final code = await vault.create(
      password: 'correct horse battery staple',
      withRecovery: true,
    );
    final normalized = code!.toLowerCase().replaceAll('-', ' ').trim();
    vault.lock();
    await vault.unlockWithRecovery(normalized);
    expect(vault.isUnlocked, isTrue);
  });

  test('change password re-wraps and old password stops working', () async {
    await vault.create(password: 'correct horse battery staple');
    await vault.setBackupKey('repo-1', 'random-repo-key');
    await vault.changePassword('new correct horse battery staple');
    vault.lock();
    expect(
      () => vault.unlock('correct horse battery staple'),
      throwsA(isA<VaultException>()),
    );
    await vault.unlock('new correct horse battery staple');
    expect(vault.backupKey('repo-1'), 'random-repo-key');
  });

  test('tampered ciphertext fails closed', () async {
    await vault.create(password: 'correct horse battery staple');
    final record = vault.record!;
    final json = record.toJson();
    final envelope = Map<String, dynamic>.from(
      json['dataEnvelope'] as Map<String, dynamic>,
    );
    final cipher = base64Decode(envelope['cipherText'] as String);
    cipher[0] ^= 0xff;
    envelope['cipherText'] = base64Encode(cipher);
    json['dataEnvelope'] = envelope;
    await store.write(VaultRecord.fromJson(json));

    final reopened = VaultService(store: store, params: VaultKdfParams.test);
    await reopened.init();
    expect(
      () => reopened.unlock('correct horse battery staple'),
      throwsA(isA<VaultException>()),
    );
  });

  test('persists across service instances', () async {
    await vault.create(password: 'correct horse battery staple');
    await vault.setBackupKey('repo-1', 'random-repo-key');

    final reopened = VaultService(store: store, params: VaultKdfParams.test);
    await reopened.init();
    expect(reopened.status, VaultStatus.locked);
    await reopened.unlock('correct horse battery staple');
    expect(reopened.backupKey('repo-1'), 'random-repo-key');
  });

  test('recovery code has a verifiable checksum', () {
    final crypto = VaultCrypto();
    final code = crypto.newRecoveryCode();
    expect(crypto.normalizeRecoveryCode(code), code);
    final broken =
        code.substring(0, code.length - 1) + (code.endsWith('0') ? '1' : '0');
    expect(
      () => crypto.normalizeRecoveryCode(broken),
      throwsA(isA<VaultException>()),
    );
  });

  test(
    'passkey envelope unlocks a vault without the account password',
    () async {
      final secret = List<int>.generate(32, (index) => index + 1);
      final code = await vault.createWithPasskey(
        credentialId: 'cred-1',
        rpId: 'localhost',
        prfSalt: 'salt-1',
        secret: secret,
        withRecovery: true,
      );
      expect(code, isNotNull);
      expect(vault.hasPasskey, isTrue);
      await vault.setBackupKey('repo-1', 'passkey-repo-key');

      vault.lock();
      expect(() => vault.unlock('unknown'), throwsA(isA<VaultException>()));
      await vault.unlockWithPasskeySecret(secret);
      expect(vault.status, VaultStatus.unlocked);
      expect(vault.backupKey('repo-1'), 'passkey-repo-key');

      final record = vault.currentRecord!;
      final decoded = VaultRecord.decode(record.encode());
      expect(decoded.passkey?.credentialId, 'cred-1');
      expect(decoded.passkey?.rpId, 'localhost');
    },
  );

  test('wrong passkey secret cannot unlock', () async {
    final secret = List<int>.generate(32, (index) => index + 1);
    await vault.createWithPasskey(
      credentialId: 'cred-1',
      rpId: 'localhost',
      prfSalt: 'salt-1',
      secret: secret,
    );
    vault.lock();
    expect(
      () => vault.unlockWithPasskeySecret(List<int>.filled(32, 9)),
      throwsA(isA<VaultException>()),
    );
    expect(vault.status, VaultStatus.locked);
  });
}
