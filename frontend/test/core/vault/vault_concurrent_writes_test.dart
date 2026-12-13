import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/vault/vault_models.dart';
import 'package:syncter/src/core/vault/vault_service.dart';
import 'package:syncter/src/core/vault/vault_store.dart';

void main() {
  const password = 'correct horse battery staple';

  test('two services on one store keep each other\'s writes', () async {
    final store = MemoryVaultStore();
    final a = VaultService(store: store, params: VaultKdfParams.test);
    final b = VaultService(store: store, params: VaultKdfParams.test);
    await a.create(password: password);
    await b.init();
    await b.unlock(password);

    await a.setBackupKey('r1', 'k1');
    await b.setBackupKey('r2', 'k2');

    expect(b.backupKey('r1'), 'k1');
    expect(b.generation, 3);
    expect(await a.reloadFromDisk(), isTrue);
    expect(a.backupKey('r2'), 'k2');
  });

  test(
    'file store: a password change keeps the other writer\'s data',
    () async {
      final dir = Directory.systemTemp.createTempSync(
        'vault_concurrent_writes',
      );
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/syncter-vault.json');
      final a = VaultService(
        store: FileVaultStore(file),
        params: VaultKdfParams.test,
      );
      final b = VaultService(
        store: FileVaultStore(file),
        params: VaultKdfParams.test,
      );
      await a.create(password: password);
      await b.init();
      await b.unlock(password);

      await a.setBackupKey('r1', 'k1');
      await a.setSetting('x', 1);
      await b.changePassword('new correct horse battery staple');

      final c = VaultService(
        store: FileVaultStore(file),
        params: VaultKdfParams.test,
      );
      await c.init();
      await c.unlock('new correct horse battery staple');
      expect(c.setting('x'), 1);
      expect(c.backupKey('r1'), 'k1');
      expect(c.generation, 4);
    },
  );

  test('a replaced vault locks the old service', () async {
    final store = MemoryVaultStore();
    final a = VaultService(store: store, params: VaultKdfParams.test);
    // Both vaults are at generation 1: the data nonce tells them apart.
    await a.create(password: password);

    final b = VaultService(store: store, params: VaultKdfParams.test);
    await b.init();
    await b.deleteVault();
    await b.create(password: 'another secure password');

    await expectLater(
      a.setBackupKey('r2', 'k2'),
      throwsA(
        isA<VaultException>().having((e) => e.code, 'code', 'vault_replaced'),
      ),
    );
    expect(a.status, VaultStatus.locked);
  });

  test('reloadFromDisk reports no change when nothing was written', () async {
    final store = MemoryVaultStore();
    final a = VaultService(store: store, params: VaultKdfParams.test);
    await a.create(password: password);
    expect(await a.reloadFromDisk(), isFalse);
  });

  test('a vault another process created shows up as locked', () async {
    final store = MemoryVaultStore();
    final app = VaultService(store: store, params: VaultKdfParams.test);
    expect(await app.init(), VaultStatus.uninitialized);

    final cli = VaultService(store: store, params: VaultKdfParams.test);
    await cli.create(password: password);

    expect(await app.reloadFromDisk(), isTrue);
    expect(app.status, VaultStatus.locked);
    await app.unlock(password);
    expect(app.isUnlocked, isTrue);
  });
}
