import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/vault/vault_models.dart';
import 'package:syncter/src/core/vault/vault_service.dart';
import 'package:syncter/src/core/vault/vault_store.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late PathProviderPlatform previousPathProvider;
  late AppDatabase database;
  late VaultService vault;
  late _MemorySecureStorage storage;
  late RepositoryConfigService service;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('syncter-repo-config');
    previousPathProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _TestPathProvider(tempDir.path);
  });

  tearDownAll(() async {
    PathProviderPlatform.instance = previousPathProvider;
    await tempDir.delete(recursive: true);
  });

  setUp(() async {
    database = AppDatabase();
    // Force schema creation before clearing any rows.
    await database.customSelect('SELECT 1').get();
    await database.delete(database.repositories).go();
    await database.delete(database.appPreferences).go();

    vault = VaultService(
      store: MemoryVaultStore(),
      params: VaultKdfParams.test,
    );
    await vault.init();
    await vault.create(password: 'correct horse battery staple');

    storage = _MemorySecureStorage();
    service = RepositoryConfigService(database, storage, vault);
  });

  tearDown(() async {
    await database.close();
  });

  test(
    'saving stores the key in the vault and leaves the DB column empty',
    () async {
      const repository = RepositoryConfig(
        id: 'repo-1',
        name: 'Personal archive',
        path: '/tmp/personal',
        password: 'legacy-plaintext',
      );

      await service.addRepository(repository);

      final row = await database.select(database.repositories).getSingle();
      expect(row.password, isEmpty);
      expect(vault.backupKey('repo-1'), 'legacy-plaintext');

      final loaded = await service.getRepositories();
      expect(loaded.single.password, 'legacy-plaintext');
      expect(service.lastVaultError, isNull);
    },
  );

  test('loading a legacy row migrates it and clears plaintext', () async {
    await database
        .into(database.repositories)
        .insert(
          RepositoriesCompanion.insert(
            id: 'repo-legacy',
            name: 'Old backup',
            path: '/tmp/old',
            password: 'old-secret',
          ),
        );

    final loaded = await service.getRepositories();

    expect(loaded.single.password, 'old-secret');
    expect(vault.backupKey('repo-legacy'), 'old-secret');
    final row = await database.select(database.repositories).getSingle();
    expect(row.password, isEmpty);
  });

  test(
    'explicit migration is idempotent and clears every legacy row',
    () async {
      for (final id in ['repo-a', 'repo-b']) {
        await database
            .into(database.repositories)
            .insert(
              RepositoriesCompanion.insert(
                id: id,
                name: id,
                path: '/tmp/$id',
                password: 'secret-$id',
              ),
            );
      }

      expect(await service.migrateLegacyPasswords(), 2);
      expect(vault.backupKey('repo-a'), 'secret-repo-a');
      expect(vault.backupKey('repo-b'), 'secret-repo-b');

      final rows = await database.select(database.repositories).get();
      expect(rows.every((row) => row.password.isEmpty), isTrue);
      expect(await service.migrateLegacyPasswords(), 0);
    },
  );

  test(
    'locked vault returns empty passwords and preserves the legacy row',
    () async {
      await database
          .into(database.repositories)
          .insert(
            RepositoriesCompanion.insert(
              id: 'repo-locked',
              name: 'Locked backup',
              path: '/tmp/locked',
              password: 'still-in-sqlite',
            ),
          );

      vault.lock();
      final loaded = await service.getRepositories();

      expect(loaded.single.password, isEmpty);
      expect(service.lastVaultError?.code, 'vault_locked');

      final row = await database.select(database.repositories).getSingle();
      expect(row.password, 'still-in-sqlite');

      expect(
        () => service.migrateLegacyPasswords(),
        throwsA(isA<VaultException>()),
      );
    },
  );

  test('locked vault refuses to save a key or plaintext row', () async {
    vault.lock();

    await expectLater(
      service.addRepository(
        const RepositoryConfig(
          id: 'repo-locked-write',
          name: 'Locked write',
          path: '/tmp/locked-write',
          password: 'must-not-be-persisted',
        ),
      ),
      throwsA(isA<VaultException>()),
    );

    expect(await database.select(database.repositories).get(), isEmpty);
    expect(service.lastVaultError?.code, 'vault_locked');
  });

  test('the vault value wins over a stale plaintext copy', () async {
    await vault.setBackupKey('repo-authoritative', 'vault-key');
    await database
        .into(database.repositories)
        .insert(
          RepositoriesCompanion.insert(
            id: 'repo-authoritative',
            name: 'Authoritative',
            path: '/tmp/authoritative',
            password: 'stale-plaintext',
          ),
        );

    final loaded = await service.getRepositories();

    expect(loaded.single.password, 'vault-key');
    final row = await database.select(database.repositories).getSingle();
    expect(row.password, isEmpty);
  });

  test('legacy secure-storage JSON is migrated into the vault', () async {
    storage.values['syncter_repositories'] = jsonEncode([
      {
        'id': 'repo-json',
        'name': 'JSON backup',
        'path': '/tmp/json',
        'password': 'json-secret',
      },
    ]);

    final loaded = await service.getRepositories();

    expect(loaded.single.password, 'json-secret');
    expect(vault.backupKey('repo-json'), 'json-secret');
    final row = await database.select(database.repositories).getSingle();
    expect(row.password, isEmpty);
    expect(storage.values, isEmpty);
  });

  test('a locked keyring skips the legacy migration without failing', () async {
    storage.values['syncter_repositories'] = '[]';
    storage.locked = true;

    expect(await service.getRepositories(), isEmpty);
    // The legacy copy stays for the next launch to migrate.
    expect(storage.values, contains('syncter_repositories'));
  });

  test('removing a repository also removes its vault key', () async {
    const repository = RepositoryConfig(
      id: 'repo-remove',
      name: 'Remove me',
      path: '/tmp/remove',
      password: 'remove-secret',
      type: 's3',
    );
    await service.addRepository(repository);
    expect(vault.backupKey('repo-remove'), 'remove-secret');

    await service.removeRepository('repo-remove');

    expect(vault.backupKey('repo-remove'), isNull);
    expect(await database.select(database.repositories).get(), isEmpty);
  });
}

class _TestPathProvider extends PathProviderPlatform {
  _TestPathProvider(this.root);

  final String root;

  @override
  Future<String?> getApplicationSupportPath() async => root;

  @override
  Future<String?> getTemporaryPath() async => root;

  @override
  Future<String?> getApplicationDocumentsPath() async => root;
}

class _MemorySecureStorage extends FlutterSecureStorage {
  final Map<String, String> values = {};

  /// Mimics libsecret with a locked keyring.
  bool locked = false;

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (locked) throw PlatformException(code: 'KeyringLocked');
    return values[key];
  }

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    values.remove(key);
  }
}
