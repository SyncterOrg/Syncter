import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/vault/vault_models.dart';
import 'package:syncter/src/core/vault/vault_service.dart';
import 'package:syncter/src/core/vault/vault_store.dart';

void main() {
  final writePath = Platform.environment['WRITE_GO_VECTOR'];
  final goVectorFile = File('../go/internal/vault/testdata/go_vault.json');

  test(
    'writes a vault for the Go port',
    () async {
      final dir = Directory.systemTemp.createTempSync('vault_go_vector');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/vault.json');
      final service = VaultService(
        store: FileVaultStore(file),
        params: VaultKdfParams.test,
      );
      await service.init();
      final recoveryCode = await service.create(
        password: 'correct horse battery staple',
        withRecovery: true,
      );
      await service.setBackupKey('repo-1', 'secret-1');
      await service.setSetting('theme', 'dark');
      expect(service.backupKey('repo-1'), 'secret-1');
      expect(service.setting('theme'), 'dark');

      final record = jsonDecode(await file.readAsString());
      final payload = jsonEncode({
        'password': 'correct horse battery staple',
        'recoveryCode': recoveryCode,
        'record': record,
      });
      File(writePath!).writeAsStringSync(payload);
    },
    skip: writePath == null || writePath.isEmpty
        ? 'WRITE_GO_VECTOR is not set to an output file path'
        : false,
  );

  test(
    'reads a vault written by the Go port',
    () async {
      final vector =
          jsonDecode(await goVectorFile.readAsString()) as Map<String, dynamic>;
      final dir = Directory.systemTemp.createTempSync('vault_go_read');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/vault.json');
      await file.writeAsString(jsonEncode(vector['record']));

      final service = VaultService(
        store: FileVaultStore(file),
        params: VaultKdfParams.test,
      );
      await service.init();
      await service.unlock(vector['password'] as String);
      expect(service.backupKey('repo-go'), 'secret-go');
      expect(service.setting('from'), 'go');

      final second = VaultService(
        store: FileVaultStore(file),
        params: VaultKdfParams.test,
      );
      await second.init();
      await second.unlockWithRecovery(vector['recoveryCode'] as String);
      expect(second.backupKey('repo-go'), 'secret-go');
      expect(second.setting('from'), 'go');
    },
    skip: goVectorFile.existsSync()
        ? false
        : '${goVectorFile.path} has not been generated',
  );
}
