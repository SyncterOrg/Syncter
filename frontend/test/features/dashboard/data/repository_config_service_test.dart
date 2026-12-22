import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ignore/exclude_rules.dart';
import 'package:syncter/src/core/vault/secure_storage.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late PathProviderPlatform previousPathProvider;
  late AppDatabase database;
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

    storage = _MemorySecureStorage();
    service = RepositoryConfigService(database, storage);
  });

  tearDown(() async {
    await database.close();
  });

  test('saving keeps no backup key in the database', () async {
    const repository = RepositoryConfig(
      id: 'repo-1',
      name: 'Personal archive',
      path: '/tmp/personal',
    );

    await service.addRepository(repository);

    final row = await database.select(database.repositories).getSingle();
    expect(row.password, isEmpty);
    final loaded = await service.getRepositories();
    expect(loaded.single.id, 'repo-1');
  });

  test(
    'a legacy password column never reaches the loaded repository',
    () async {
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

      expect(loaded.single.id, 'repo-legacy');

      await service.saveExcludeRules('repo-legacy', ExcludeRules.empty());
      final row = await database.select(database.repositories).getSingle();
      expect(row.password, isEmpty);
    },
  );

  test('legacy secure-storage JSON is migrated without its password', () async {
    storage.values['syncter_repositories'] = jsonEncode([
      {
        'id': 'repo-json',
        'name': 'JSON backup',
        'path': '/tmp/json',
        'password': 'json-secret',
      },
    ]);

    final loaded = await service.getRepositories();

    expect(loaded.single.id, 'repo-json');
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

  test('removing a repository deletes its row', () async {
    const repository = RepositoryConfig(
      id: 'repo-remove',
      name: 'Remove me',
      path: '/tmp/remove',
      type: 's3',
    );
    await service.addRepository(repository);

    await service.removeRepository('repo-remove');

    expect(await database.select(database.repositories).get(), isEmpty);
  });

  test('removing a local backup keeps its files', () async {
    final folder = await Directory('${tempDir.path}/NAS backup/data')
        .create(recursive: true);
    final pack = File('${folder.path}/pack');
    await pack.writeAsString('stored versions');
    await service.addRepository(
      RepositoryConfig(
        id: 'repo-local',
        name: 'NAS backup',
        path: folder.parent.path,
      ),
    );

    await service.removeRepository('repo-local');

    expect(await service.getRepositories(), isEmpty);
    expect(await pack.readAsString(), 'stored versions');
  });

  test('a removed backup leaves no names on this device', () async {
    final calls = <(String, Object?)>[];
    var fails = false;
    service = RepositoryConfigService(
      database,
      storage,
      engine: (method, payload) async {
        final request = jsonDecode(payload) as Map;
        final rows = await database.select(database.repositories).get();
        calls.add((method, request['backup'] ?? request['place']));
        if (method == 'backupToken') {
          // The engine reads the token from the backup's row.
          final known = rows.any((row) => row.id == request['backup']);
          return {
            'success': known,
            'code': known ? '' : 'NOT_FOUND',
            'data': {'token': 'token-${request['backup']}'},
          };
        }
        return {'success': !fails, 'code': fails ? 'IO_ERROR' : ''};
      },
    );
    for (final id in ['one', 'two', 'three']) {
      await service.addRepository(
        RepositoryConfig(id: id, name: id, path: '/tmp/$id'),
      );
    }

    await service.removeRepository('one');
    await service.forgetRepositories({'two'});
    expect(calls, [
      ('backupToken', 'one'),
      ('forget', 'snap:token-one'),
      ('backupToken', 'two'),
      ('forget', 'snap:token-two'),
    ]);

    fails = true;
    await service.removeRepository('three');
    expect(await service.getRepositories(), isEmpty);
  });

  test('two changes made at the same time are both kept', () async {
    await service.addRepository(
      const RepositoryConfig(id: 'one', name: 'One', path: '/tmp/one'),
    );
    await service.addRepository(
      const RepositoryConfig(id: 'two', name: 'Two', path: '/tmp/two'),
    );
    const rules = ExcludeRules(entries: [ExcludeEntry.pattern('*.tmp')]);

    await Future.wait([
      service.updateRepository('one', (row) => row.copyWith(name: 'Renamed')),
      service.saveExcludeRules('one', rules),
      service.updateRepository(
        'two',
        (row) => row.copyWith(defaultCompression: 'max'),
      ),
      service.addRepository(
        const RepositoryConfig(id: 'three', name: 'Three', path: '/tmp/three'),
      ),
    ]);

    final rows = {
      for (final row in await service.getRepositories()) row.id: row,
    };
    expect(rows.keys, unorderedEquals(['one', 'two', 'three']));
    expect(rows['one']!.name, 'Renamed');
    expect(rows['one']!.excludeRules, rules);
    expect(rows['two']!.defaultCompression, 'max');
  });

  test('a change to a backup that is gone is refused', () async {
    await expectLater(
      service.updateRepository('gone', (row) => row.copyWith(name: 'x')),
      throwsStateError,
    );
    expect(await database.select(database.repositories).get(), isEmpty);
  });

  test('a backup is found by its location', () async {
    await service.addRepository(
      const RepositoryConfig(id: 'nas', name: 'NAS', path: '/tmp/nas'),
    );

    final found = await service.repositoryAtLocation(
      const RepositoryConfig(
        id: 'new',
        name: 'new',
        path: ' /tmp/nas ',
        remoteName: 'local',
      ),
    );

    expect(found?.id, 'nas');
  });

  test('a new backup at a listed location replaces that row only', () async {
    for (final id in ['a', 'b']) {
      await service.addRepository(
        RepositoryConfig(id: id, name: id, path: '/tmp/$id'),
      );
    }

    await service.addRepository(
      const RepositoryConfig(id: 'c', name: 'c', path: '/tmp/a'),
    );

    final rows = await service.getRepositories();
    expect(rows.map((row) => row.id), unorderedEquals(['b', 'c']));
    expect(await service.getSelectedRepositoryId(), 'c');
  });

  test('exclude rules are stored in exclude_json and loaded back', () async {
    const repository = RepositoryConfig(
      id: 'repo-rules',
      name: 'Rules backup',
      path: '/tmp/rules',
    );
    await service.addRepository(repository);
    const rules = ExcludeRules(
      entries: [
        ExcludeEntry.path('/tmp/rules/Videos/raw'),
        ExcludeEntry.pattern('*.tmp'),
      ],
      followGitignore: true,
      followStignore: false,
    );
    await service.saveExcludeRules('repo-rules', rules);

    final row = await database.select(database.repositories).getSingle();
    expect(row.excludeJson, rules.toJsonString());
    final loaded = await service.getRepositories();
    expect(loaded.single.excludeRules, rules);

    final reset = rules.withFollowGitignore(null).withFollowStignore(null);
    await service.saveExcludeRules('repo-rules', reset);
    expect(
      (await service.getRepositories()).single.excludeRules,
      const ExcludeRules(
        entries: [
          ExcludeEntry.path('/tmp/rules/Videos/raw'),
          ExcludeEntry.pattern('*.tmp'),
        ],
      ),
    );
  });

  test('on Linux the legacy pick-up reads the private file and finds '
      'nothing', () async {
    final file = File('${tempDir.path}/syncter-background-key.json');
    final linuxStorage = createSecureStorage(
      linux: true,
      keyring: _FailsIfCalled(),
      file: () async => file,
    );
    final linuxService = RepositoryConfigService(database, linuxStorage);

    final loaded = await linuxService.getRepositories();

    expect(loaded, isEmpty);
    // The legacy values only ever lived in the keyring, which Linux never
    // reads: the pick-up finds nothing, writes nothing
    // and deletes nothing.
    expect(file.existsSync(), isFalse);
  });

  test('a damaged private file does not fail the repository list', () async {
    final file = File('${tempDir.path}/syncter-background-key.json');
    await file.writeAsString('not json at all');
    final keyring = _FailsIfCalled();
    final linuxService = RepositoryConfigService(
      database,
      createSecureStorage(
        linux: true,
        keyring: keyring,
        file: () async => file,
      ),
    );
    await database
        .into(database.repositories)
        .insert(
          RepositoriesCompanion.insert(
            id: 'repo-damaged',
            name: 'Readable list',
            path: '/tmp/damaged',
            password: '',
          ),
        );

    final loaded = await linuxService.getRepositories();

    expect(loaded.single.id, 'repo-damaged');
    expect(keyring.calls, 0, reason: 'no keyring call at all');
    expect(
      await file.readAsString(),
      'not json at all',
      reason: 'a damaged record must never be replaced',
    );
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
