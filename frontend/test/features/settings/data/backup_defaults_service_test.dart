import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/vault/secure_storage.dart';
import 'package:syncter/src/features/auth/data/sync_client_service.dart';
import 'package:syncter/src/features/settings/data/backup_defaults_service.dart';

/// A keyring that answers every call the way a locked Secret Service does.
class _LockedSecureStorage extends FlutterSecureStorage {
  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      throw PlatformException(code: 'KeyringLocked');

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      throw PlatformException(code: 'KeyringLocked');
}

class _TestPathProvider extends PathProviderPlatform {
  _TestPathProvider(this.root);

  final String root;

  @override
  Future<String?> getApplicationSupportPath() async => root;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late PathProviderPlatform previousPathProvider;
  late AppDatabase database;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('syncter-backup-defaults');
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
    await database.delete(database.appPreferences).go();
  });

  tearDown(() async {
    await database.close();
  });

  BackupDefaultsService makeService() => BackupDefaultsService(
    database,
    _LockedSecureStorage(),
    SyncClientService(database: database),
  );

  test('a locked keyring skips the legacy migration like a missing value', () async {
    final defaults = await makeService().getGlobalDefaults();

    expect(defaults.compression, kBackupCompressionAuto);
    expect(defaults.browseCacheMemoryCapMB, 512);
  });

  test('a locked keyring does not block saving defaults', () async {
    final service = makeService();

    await service.setGlobalCompression(kBackupCompressionFastest);

    expect((await service.getGlobalDefaults()).compression, kBackupCompressionFastest);
  });

  test('on Linux the legacy pick-up reads the private file and finds '
      'nothing', () async {
    final file = File('${tempDir.path}/syncter-background-key.json');
    final service = BackupDefaultsService(
      database,
      createSecureStorage(
        linux: true,
        keyring: _FailsIfCalled(),
        file: () async => file,
      ),
      SyncClientService(database: database),
    );

    final defaults = await service.getGlobalDefaults();

    expect(defaults.compression, kBackupCompressionAuto);
    expect(defaults.browseCacheMemoryCapMB, 512);
    // The legacy value only ever lived in the keyring, which Linux never
    // reads: the pick-up finds nothing, writes nothing
    // and deletes nothing.
    expect(file.existsSync(), isFalse);
  });

  test('a damaged private file leaves the defaults at their built-ins and '
      'does not block saving', () async {
    final file = File('${tempDir.path}/syncter-background-key.json');
    await file.writeAsString('not json at all');
    final keyring = _FailsIfCalled();
    final service = BackupDefaultsService(
      database,
      createSecureStorage(
        linux: true,
        keyring: keyring,
        file: () async => file,
      ),
      SyncClientService(database: database),
    );

    final defaults = await service.getGlobalDefaults();

    expect(defaults.compression, kBackupCompressionAuto);
    expect(defaults.browseCacheMemoryCapMB, 512);
    await service.setGlobalCompression(kBackupCompressionFastest);
    expect(
      (await service.getGlobalDefaults()).compression,
      kBackupCompressionFastest,
    );

    expect(keyring.calls, 0, reason: 'no keyring call at all');
    expect(
      await file.readAsString(),
      'not json at all',
      reason: 'a damaged record must never be replaced',
    );
  });
}

/// A keyring that fails the test the moment anything calls it: on Linux the
/// legacy pick-up must never reach the system keyring.
class _FailsIfCalled extends FlutterSecureStorage {
  int calls = 0;

  Never _called(String method) {
    calls += 1;
    return fail('the keyring must not be called on Linux ($method)');
  }

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => _called('read');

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
  }) async => _called('write');

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => _called('delete');
}
