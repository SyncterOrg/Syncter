import 'dart:io';

import 'package:drift/drift.dart' show InsertMode;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/database/external_change_monitor.dart';
import 'package:syncter/src/core/vault/vault_models.dart';
import 'package:syncter/src/core/vault/vault_service.dart';
import 'package:syncter/src/core/vault/vault_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late String path;
  late AppDatabase database;
  late AppDatabase other;
  late ExternalChangeMonitor monitor;
  late int changes;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('syncter-external-change');
    path = '${tempDir.path}/syncter.sqlite';
    database = AppDatabase.test(NativeDatabase(File(path)));
    // onCreate must run before a second connection opens the same file.
    await database.select(database.appPreferences).get();
    other = AppDatabase.test(NativeDatabase(File(path)));
    changes = 0;
    monitor = ExternalChangeMonitor(
      database: database,
      onDatabaseChanged: () => changes++,
    );
  });

  tearDown(() async {
    monitor.stop();
    await other.close();
    await database.close();
    await tempDir.delete(recursive: true);
  });

  test('the first check only records the baseline', () async {
    expect(await monitor.check(), isFalse);
    expect(changes, 0);
  });

  test('a write by another connection is reported exactly once', () async {
    expect(await monitor.check(), isFalse);

    await other
        .into(other.appPreferences)
        .insert(
          AppPreferencesCompanion.insert(key: 'external', value: '1'),
          mode: InsertMode.insertOrIgnore,
        );

    expect(await monitor.check(), isTrue);
    expect(changes, 1);

    expect(await monitor.check(), isFalse);
    expect(changes, 1);
  });

  test('the monitored connection ignores its own writes', () async {
    expect(await monitor.check(), isFalse);

    await database
        .into(database.appPreferences)
        .insert(
          AppPreferencesCompanion.insert(key: 'own', value: '1'),
          mode: InsertMode.insertOrIgnore,
        );

    expect(await monitor.check(), isFalse);
    expect(changes, 0);
  });

  test('start/stop control the periodic timer', () async {
    monitor.start();
    monitor.start(); // no-op
    await monitor.check();
    monitor.stop();
    monitor.stop(); // no-op
    expect(changes, 0);
  });

  test('a vault written by another process is reloaded', () async {
    final store = MemoryVaultStore();
    final appVault = VaultService(store: store, params: VaultKdfParams.test);
    await appVault.create(password: 'correct horse battery staple');
    final cliVault = VaultService(store: store, params: VaultKdfParams.test);
    await cliVault.init();
    await cliVault.unlock('correct horse battery staple');
    var vaultChanges = 0;
    final withVault = ExternalChangeMonitor(
      database: database,
      onDatabaseChanged: () {},
      vault: appVault,
      onVaultChanged: () => vaultChanges++,
    );

    await withVault.check();
    expect(vaultChanges, 0);
    await cliVault.setBackupKey('repo', 'key');
    await withVault.check();
    expect(vaultChanges, 1);
    expect(appVault.backupKey('repo'), 'key');
  });
}
