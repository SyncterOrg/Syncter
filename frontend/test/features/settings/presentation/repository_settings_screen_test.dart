import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:riverpod/misc.dart' show Override;
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/ffi/selected_repository_session.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/vault/vault_providers.dart';
import 'package:syncter/src/core/vault/vault_service.dart';
import 'package:syncter/src/core/vault/vault_store.dart';
import 'package:syncter/src/core/widgets/tone/tone_button.dart';
import 'package:syncter/src/features/connections/data/connection_service.dart';
import 'package:syncter/src/features/connections/domain/connection.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/data/repository_metadata_cache_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/settings/application/pending_repository_removal_provider.dart';
import 'package:syncter/src/features/settings/data/backup_defaults_service.dart';
import 'package:syncter/src/features/settings/data/sync_preferences_service.dart';
import 'package:syncter/src/features/settings/presentation/repository_settings_screen.dart';
import 'package:syncter/src/features/sync/data/mirrored_repository_sync_service.dart';
import 'package:syncter/src/features/sync/data/sync_policy_service.dart';

const _repository = RepositoryConfig(
  id: 'repo-1',
  name: 'MacBook Pro',
  path: '/Users/me/Backups',
  password: 'secret',
);

const _otherRepository = RepositoryConfig(
  id: 'repo-2',
  name: 'Studio NAS',
  path: '/Volumes/Studio',
  password: 'other-secret',
);

final _keys = <RepositoryKeyInfo>[
  const RepositoryKeyInfo(
    id: '3f2a9c11-current',
    current: true,
    username: 'user',
    hostname: 'macbook',
  ),
  const RepositoryKeyInfo(
    id: '9c4de20b-secondary',
    current: false,
    username: 'user',
    hostname: 'studio-imac',
  ),
];

class _FakeFfi implements FFIRepository {
  List<RepositoryKeyInfo> keys = [..._keys];
  final removedKeys = <String>[];
  final addedKeys = <_AddedKey>[];
  final repairSnapshotsCalls = <_RepairCall>[];
  final repairIndexReadAll = <bool>[];
  final pruneCalls = <_PruneCall>[];
  final cancelled = <String>[];
  bool layoutAvailable = true;
  Object? webDavError;
  Completer<int>? unlockCompleter;

  @override
  Future<List<RepositoryKeyInfo>> listKeys(String password) async => keys;

  @override
  Future<void> removeKey({required String password, required String id}) async {
    removedKeys.add(id);
    keys = [
      for (final key in keys)
        if (key.id != id) key,
    ];
  }

  @override
  Future<String> addKey({
    required String password,
    required String newPassword,
    String username = '',
    String hostname = '',
  }) async {
    addedKeys.add(
      _AddedKey(password: newPassword, username: username, hostname: hostname),
    );
    return 'a41f8e0c12345678';
  }

  @override
  Future<Map<String, dynamic>> check(
    String password, {
    bool readData = false,
  }) async => {'healthy': true};

  @override
  Future<Map<String, dynamic>> repairSnapshots({
    required String password,
    List<String> snapshotIds = const [],
    bool dryRun = true,
    bool forget = false,
    bool confirm = false,
  }) async {
    repairSnapshotsCalls.add(
      _RepairCall(dryRun: dryRun, forget: forget, confirm: confirm),
    );
    return {
      'results': [
        {'id': 'a'},
      ],
    };
  }

  @override
  Future<void> repairIndex(
    String password, {
    bool readAllPacks = false,
    bool confirm = false,
  }) async => repairIndexReadAll.add(readAllPacks);

  @override
  Future<int> unlockRepository(
    String password, {
    bool removeAll = false,
    bool confirm = false,
  }) async => unlockCompleter?.future ?? 3;

  @override
  Future<Map<String, dynamic>> repositoryLayout() async => {
    'upgrade_available': layoutAvailable,
  };

  @override
  Future<Map<String, dynamic>> upgradeRepositoryLayout(String password) async =>
      {'moved': 5};

  @override
  Future<Map<String, dynamic>> upgradeRepositoryLayoutProgress() async => {
    'total': 10,
    'moved': 4,
  };

  @override
  Future<Map<String, dynamic>> startWebDav(String password) async {
    if (webDavError != null) throw webDavError!;
    return {'url': 'http://127.0.0.1:58942/vault', 'token': '7f3a9c'};
  }

  @override
  Future<void> stopWebDav() async {}

  @override
  Future<void> registerRemote(
    String remoteName,
    Map<String, String> config,
  ) async {}

  @override
  Future<void> prune(
    String password,
    String unusedPercent, {
    bool dryRun = false,
    bool repackCacheableOnly = false,
    bool repackUncompressed = false,
    int maxRepackBytes = 0,
    int smallPackBytes = 0,
  }) async {
    pruneCalls.add(
      _PruneCall(
        dryRun: dryRun,
        repackCacheableOnly: repackCacheableOnly,
        repackUncompressed: repackUncompressed,
      ),
    );
  }

  @override
  Future<Map<String, dynamic>> copySnapshots(
    SnapshotCopyRequest request,
  ) async => {
    'copied': [1, 2],
    'skipped': [3],
  };

  @override
  Future<Map<String, dynamic>> copyProgress() async => {
    'stats': {
      'snapshots': 12,
      'data_blobs': 3402,
      'tree_blobs': 9,
      'packs_total': 100,
      'packs_copied': 44,
      'skipped': 0,
    },
  };

  @override
  Future<void> cancelCopy() async {}

  @override
  Future<bool> cancelOperation(String kind) async {
    cancelled.add(kind);
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeFacade implements SelectedRepositorySessionFacade {
  _FakeFacade(this.repo);

  final FFIRepository repo;

  @override
  Future<ConnectedSelectedRepository> connectRepository(
    RepositoryConfig repository, {
    String? serializedRemoteConfig,
  }) async => ConnectedSelectedRepository(
    repository: repository,
    ffiRepository: repo,
    effectiveRemote: 'local',
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeConfigs implements RepositoryConfigService {
  _FakeConfigs([List<RepositoryConfig>? initial])
    : repositories = [
        ...(initial ?? const [_repository]),
      ];

  final List<RepositoryConfig> repositories;
  final saved = <RepositoryConfig>[];
  final removed = <String>[];
  final selectedIds = <String>[];

  @override
  Future<List<RepositoryConfig>> getRepositories() async => [...repositories];

  @override
  Future<void> addRepository(RepositoryConfig repo) async {
    saved.add(repo);
    final index = repositories.indexWhere((entry) => entry.id == repo.id);
    if (index >= 0) {
      repositories[index] = repo;
    } else {
      repositories.add(repo);
    }
  }

  @override
  Future<void> removeRepository(String id) async {
    removed.add(id);
    repositories.removeWhere((entry) => entry.id == id);
  }

  @override
  Future<void> setSelectedRepositoryId(String? id) async =>
      selectedIds.add(id ?? '');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePreferences implements SyncPreferencesService {
  @override
  Future<SyncPreferences> getSettings() async =>
      SyncPreferences.defaults.copyWith(syncOnConfigurationChange: false);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePolicies implements SyncPolicyService {
  final deleted = <String>[];

  @override
  Future<void> deletePolicy(String repositoryId) async =>
      deleted.add(repositoryId);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeMirroredSync implements MirroredRepositorySyncService {
  @override
  Future<void> pushLocalRepositories({
    RepositoryConfig? onlyRepository,
    Map<String, dynamic>? backupConfig,
  }) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeMetadata implements RepositoryMetadataStore {
  @override
  Future<void> removeRepositoryStats(String repositoryId) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeDefaults implements BackupDefaultsService {
  @override
  Future<String> getGlobalCompression() async => 'auto';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeConnections implements ConnectionService {
  _FakeConnections(this.connections);

  final List<Connection> connections;

  @override
  Future<List<Connection>> getAllConnections() async => connections;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Env {
  _Env({List<Connection>? connections, List<RepositoryConfig>? repositories})
    : connections = _FakeConnections(connections ?? const []),
      configs = _FakeConfigs(repositories);

  final ffi = _FakeFfi();
  final _FakeConfigs configs;
  final policies = _FakePolicies();
  final _FakeConnections connections;

  List<Override> get overrides => [
    selectedRepositorySessionFacadeProvider.overrideWithValue(_FakeFacade(ffi)),
    vaultServiceProvider.overrideWithValue(
      VaultService(store: MemoryVaultStore()),
    ),
    backupDefaultsServiceProvider.overrideWithValue(_FakeDefaults()),
    repositoryConfigServiceProvider.overrideWithValue(configs),
    syncPreferencesServiceProvider.overrideWithValue(_FakePreferences()),
    syncPolicyServiceProvider.overrideWithValue(policies),
    mirroredRepositorySyncServiceProvider.overrideWithValue(
      _FakeMirroredSync(),
    ),
    repositoryMetadataStoreProvider.overrideWithValue(_FakeMetadata()),
    connectionServiceProvider.overrideWithValue(connections),
  ];
}

class _AddedKey {
  const _AddedKey({
    required this.password,
    required this.username,
    required this.hostname,
  });

  final String password;
  final String username;
  final String hostname;
}

class _RepairCall {
  const _RepairCall({
    required this.dryRun,
    required this.forget,
    required this.confirm,
  });

  final bool dryRun;
  final bool forget;
  final bool confirm;
}

class _PruneCall {
  const _PruneCall({
    required this.dryRun,
    required this.repackCacheableOnly,
    required this.repackUncompressed,
  });

  final bool dryRun;
  final bool repackCacheableOnly;
  final bool repackUncompressed;
}

Connection _connection({String config = '{"type":"local","name":"remote"}'}) {
  final now = DateTime(2026);
  return Connection(
    id: 'conn-1',
    provider: 's3',
    displayName: 'Cloudflare R2',
    rcloneConfig: config,
    createdAt: now,
    updatedAt: now,
  );
}

Future<void> _pump(
  WidgetTester tester,
  _Env env, {
  Size size = const Size(390, 844),
  Widget? home,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: env.overrides,
      child: MaterialApp(
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.light,
        ),
        home: home ?? const RepositorySettingsScreen(repository: _repository),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 20));
}

Future<void> _openSheet(WidgetTester tester, String rowTitle) async {
  final finder = find.text(rowTitle);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _tapSheetButton(WidgetTester tester, String label) async {
  final finder = find.widgetWithText(ToneButton, label.toUpperCase());
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _expireUndo(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 6));
  await tester.pump();
}

void main() {
  testWidgets('renders the Screen tone sections and the Sync rules rename', (
    tester,
  ) async {
    await _pump(tester, _Env());

    expect(find.text('MacBook Pro'), findsOneWidget);
    expect(find.text('BACKUP'), findsOneWidget);
    expect(find.text('KEYS'), findsOneWidget);
    expect(find.text('Rename'), findsOneWidget);
    expect(find.text('Password'), findsOneWidget);

    await tester.ensureVisible(find.text('Sync rules'));
    expect(find.text('Sync rules'), findsOneWidget);
    expect(find.text('Sync policy'), findsNothing);
  });

  testWidgets('desktop splits the sections into a side list', (tester) async {
    await _pump(tester, _Env(), size: const Size(1280, 900));

    expect(find.text('SECTIONS'), findsOneWidget);
    expect(find.text('General'), findsOneWidget);
    expect(find.text('Sharing and sync'), findsOneWidget);
    expect(find.text('Maintenance'), findsOneWidget);
    expect(find.text('Danger zone'), findsOneWidget);
    expect(find.text('Rename'), findsOneWidget);
    expect(find.text('Sync rules'), findsNothing);

    await tester.tap(find.text('Sharing and sync'));
    await tester.pumpAndSettle();
    expect(find.text('Sync rules'), findsOneWidget);
  });

  testWidgets('removing a key commits after the undo window', (tester) async {
    final env = _Env();
    await _pump(tester, env);

    await tester.tap(find.text('Remove'));
    await tester.pump();

    expect(find.text('9c4de20b'), findsNothing);
    expect(find.text('Backup key removed'), findsOneWidget);
    expect(find.text('9c4de20b · user@studio-imac'), findsOneWidget);
    expect(env.ffi.removedKeys, isEmpty);

    await _expireUndo(tester);
    expect(env.ffi.removedKeys, ['9c4de20b-secondary']);
  });

  testWidgets('Undo on a key removal prevents the engine call', (tester) async {
    final env = _Env();
    await _pump(tester, env);

    await tester.tap(find.text('Remove'));
    await tester.pump();
    expect(find.text('BACKUP KEY REMOVED'), findsNothing);

    await tester.tap(find.text('UNDO'));
    await tester.pump();
    expect(find.text('9c4de20b'), findsOneWidget);

    await tester.pump(const Duration(seconds: 6));
    expect(env.ffi.removedKeys, isEmpty);
  });

  testWidgets('removing a backup pops first and deletes after expiry', (
    tester,
  ) async {
    final env = _Env();
    await _pump(
      tester,
      env,
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      const RepositorySettingsScreen(repository: _repository),
                ),
              ),
              child: const Text('open-settings'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open-settings'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Remove this backup'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove this backup'));
    await tester.pump();

    expect(find.text('open-settings'), findsOneWidget);
    expect(find.text('Backup removed'), findsOneWidget);
    expect(env.configs.removed, isEmpty);

    await _expireUndo(tester);
    expect(env.configs.removed, ['repo-1']);
    expect(env.policies.deleted, ['repo-1']);
  });

  testWidgets('Undo keeps a removed backup', (tester) async {
    final env = _Env();
    await _pump(
      tester,
      env,
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      const RepositorySettingsScreen(repository: _repository),
                ),
              ),
              child: const Text('open-settings'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open-settings'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Remove this backup'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove this backup'));
    await tester.pump();
    await tester.tap(find.text('UNDO'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    expect(env.configs.removed, isEmpty);
  });

  testWidgets('repair review sheet gates Repair until the checkbox', (
    tester,
  ) async {
    final env = _Env();
    await _pump(tester, env);

    await _openSheet(tester, 'Repair damaged versions');
    expect(find.text('Dry run'), findsOneWidget);
    expect(find.text('RUN DRY RUN'), findsOneWidget);

    await tester.tap(find.text('Remove original damaged versions'));
    await tester.pump();
    await tester.tap(find.text('Dry run'));
    await tester.pump();
    expect(find.text('I understand originals will be removed'), findsOneWidget);

    await tester.tap(find.text('REPAIR'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(env.ffi.repairSnapshotsCalls, isEmpty);

    await tester.tap(find.text('I understand originals will be removed'));
    await tester.pump();
    await _tapSheetButton(tester, 'Repair');

    expect(env.ffi.repairSnapshotsCalls, hasLength(1));
    expect(env.ffi.repairSnapshotsCalls.single.dryRun, isFalse);
    expect(env.ffi.repairSnapshotsCalls.single.forget, isTrue);
    expect(env.ffi.repairSnapshotsCalls.single.confirm, isTrue);
    expect(find.text('Repaired 1 version(s).'), findsOneWidget);
  });

  testWidgets('unlock review sheet requires the interrupt acknowledgement', (
    tester,
  ) async {
    final env = _Env();
    await _pump(tester, env);

    await _openSheet(tester, 'Unlock backup');
    expect(find.text('Remove all locks'), findsOneWidget);
    expect(find.text('UNLOCK'), findsOneWidget);

    await tester.tap(find.text('Remove all locks'));
    await tester.pump();
    expect(
      find.text('I understand this can interrupt other devices'),
      findsOneWidget,
    );

    await tester.tap(find.text('UNLOCK'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Removed 3 locks.'), findsNothing);

    await tester.tap(
      find.text('I understand this can interrupt other devices'),
    );
    await tester.pump();
    await _tapSheetButton(tester, 'Unlock');

    expect(find.text('Removed 3 locks.'), findsOneWidget);
  });

  testWidgets('upgrade review sheet starts the format upgrade', (tester) async {
    final env = _Env();
    await _pump(tester, env);

    await _openSheet(tester, 'Upgrade backup format');
    expect(find.text('Upgrade backup format?'), findsOneWidget);

    await _tapSheetButton(tester, 'Upgrade');

    expect(
      find.text('Backup upgraded to the standard format (5 files moved).'),
      findsOneWidget,
    );
  });

  testWidgets('copy review sheet validates, then copies', (tester) async {
    final env = _Env(connections: [_connection()]);
    await _pump(tester, env);

    await _openSheet(tester, 'Copy versions to another backup');
    expect(find.text('Copy versions'), findsOneWidget);

    await _tapSheetButton(tester, 'Copy');
    expect(
      find.text('Choose a connection, path and destination password.'),
      findsOneWidget,
    );

    await tester.enterText(find.byType(TextField).at(0), 'workfiles-archive');
    await tester.enterText(find.byType(TextField).at(1), 'backups-2026');
    await _tapSheetButton(tester, 'Copy');

    expect(find.text('Copied 2 version(s); skipped 1.'), findsOneWidget);
  });

  testWidgets('clean up review sheet previews and reports on the row', (
    tester,
  ) async {
    final env = _Env();
    await _pump(tester, env);

    await _openSheet(tester, 'Clean up');
    expect(find.text('CLEAN UP'), findsOneWidget);
    expect(find.text('5% (default)'), findsOneWidget);

    await tester.tap(find.text('Dry run'));
    await tester.pump();
    await _tapSheetButton(tester, 'Preview cleanup');

    expect(env.ffi.pruneCalls, hasLength(1));
    expect(env.ffi.pruneCalls.single.dryRun, isTrue);
    expect(
      find.text('Cleanup preview complete. No data was removed.'),
      findsOneWidget,
    );
  });

  testWidgets('deep health check starts at once with progress on its row', (
    tester,
  ) async {
    final env = _Env();
    await _pump(tester, env);

    await tester.ensureVisible(find.text('Deep check'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Deep check'));
    await tester.pumpAndSettle();

    expect(find.text('Deep health check?'), findsNothing);
    expect(find.text('Status: healthy'), findsOneWidget);
  });

  testWidgets('Repair index starts at once; Read all data picks the deep '
      'repair', (tester) async {
    final env = _Env();
    await _pump(tester, env);

    await tester.ensureVisible(find.text('Repair index'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Repair index'));
    await tester.pumpAndSettle();
    expect(env.ffi.repairIndexReadAll, [false]);

    await tester.ensureVisible(find.text('Read all data'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Read all data'));
    await tester.pump();
    await tester.ensureVisible(find.text('Repair index'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Repair index'));
    await tester.pumpAndSettle();
    expect(env.ffi.repairIndexReadAll, [false, true]);
  });

  testWidgets('WebDAV stays a row with Open and Stop server', (tester) async {
    final env = _Env();
    await _pump(tester, env);

    await _openSheet(tester, 'Browse versions over WebDAV');
    expect(find.textContaining('127.0.0.1:58942'), findsOneWidget);
    expect(find.text('OPEN'), findsOneWidget);
    expect(find.text('STOP SERVER'), findsOneWidget);

    await tester.tap(find.text('STOP SERVER'));
    await tester.pumpAndSettle();
    expect(find.text('Server stopped.'), findsOneWidget);
  });

  testWidgets('rename, password, key and compression are input sheets', (
    tester,
  ) async {
    final env = _Env();
    await _pump(tester, env);

    await _openSheet(tester, 'Rename');
    await tester.enterText(find.byType(TextField), 'MacBook Pro 2026');
    await _tapSheetButton(tester, 'Save');
    expect(env.configs.saved.last.name, 'MacBook Pro 2026');

    await _openSheet(tester, 'Password');
    await tester.enterText(find.byType(TextField), 'new-secret');
    await _tapSheetButton(tester, 'Save');
    expect(env.configs.saved.last.password, 'new-secret');
    expect(find.text('Backup password updated'), findsOneWidget);

    await _openSheet(tester, 'Add password key');
    await _tapSheetButton(tester, 'Add key');
    expect(find.text('Use at least 8 characters.'), findsOneWidget);
    await tester.enterText(find.byType(TextField).at(0), 'backups-2026');
    await tester.enterText(find.byType(TextField).at(1), 'backups-2026');
    await _tapSheetButton(tester, 'Add key');
    expect(find.text('Added backup key a41f8e0c.'), findsOneWidget);

    await _openSheet(tester, 'Default backup compression');
    expect(find.text('Using global default: Auto'), findsOneWidget);
    await tester.tap(find.text('Off'));
    await tester.pump();
    await _tapSheetButton(tester, 'Save');
    expect(env.configs.saved.last.defaultCompression, 'off');
  });

  testWidgets('unlock running row hides the unsupported Cancel control', (
    tester,
  ) async {
    final env = _Env();
    env.ffi.unlockCompleter = Completer<int>();
    await _pump(tester, env);

    await _openSheet(tester, 'Unlock backup');
    await tester.tap(find.text('Remove all locks'));
    await tester.pump();
    await tester.tap(
      find.text('I understand this can interrupt other devices'),
    );
    await tester.pump();
    await _tapSheetButton(tester, 'Unlock');

    expect(find.text('Removing locks…'), findsOneWidget);
    expect(find.text('Cancel'), findsNothing);
    expect(find.bySemanticsLabel('Cancel unlock'), findsNothing);

    env.ffi.unlockCompleter!.complete(3);
    await tester.pump();
    await tester.pump();
    expect(find.text('Removed 3 locks.'), findsOneWidget);
  });

  testWidgets('leaving the screen during a key undo window commits once', (
    tester,
  ) async {
    final env = _Env();
    await _pump(
      tester,
      env,
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      const RepositorySettingsScreen(repository: _repository),
                ),
              ),
              child: const Text('open-settings'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open-settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pump();
    expect(env.ffi.removedKeys, isEmpty);

    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('open-settings'), findsOneWidget);
    expect(env.ffi.removedKeys, isEmpty);

    await _expireUndo(tester);
    expect(env.ffi.removedKeys, ['9c4de20b-secondary']);
  });

  testWidgets(
    'removing the selected backup hides it everywhere, switches selection and '
    'restores on Undo',
    (tester) async {
      final env = _Env(repositories: [_repository, _otherRepository]);
      await _pump(tester, env, home: const _RepositoriesStub());
      await tester.pumpAndSettle();
      expect(find.text('repos:MacBook Pro, Studio NAS'), findsOneWidget);
      expect(find.text('selected:MacBook Pro'), findsOneWidget);

      await tester.tap(find.text('open-settings'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Remove this backup'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove this backup'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('repos:Studio NAS'), findsOneWidget);
      expect(find.text('selected:Studio NAS'), findsOneWidget);
      expect(find.text('Backup removed'), findsOneWidget);
      expect(env.configs.removed, isEmpty);

      await tester.tap(find.text('UNDO'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('repos:MacBook Pro, Studio NAS'), findsOneWidget);
      expect(find.text('selected:MacBook Pro'), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
      expect(env.configs.removed, isEmpty);

      await tester.tap(find.text('open-settings'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Remove this backup'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove this backup'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('repos:Studio NAS'), findsOneWidget);
      await _expireUndo(tester);
      expect(env.configs.removed, ['repo-1']);
      expect(find.text('repos:Studio NAS'), findsOneWidget);
      expect(find.text('selected:Studio NAS'), findsOneWidget);
    },
  );

  testWidgets('removing the only backup leaves no selected backup', (
    tester,
  ) async {
    final env = _Env();
    await _pump(tester, env, home: const _RepositoriesStub());
    await tester.pumpAndSettle();
    expect(find.text('repos:MacBook Pro'), findsOneWidget);
    expect(find.text('selected:MacBook Pro'), findsOneWidget);

    await tester.tap(find.text('open-settings'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Remove this backup'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove this backup'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('repos:(none)'), findsOneWidget);
    expect(find.text('selected:none'), findsOneWidget);
    expect(tester.takeException(), isNull);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(_RepositoriesStub)),
      listen: false,
    );
    expect(container.read(pendingRepositoryRemovalProvider), {'repo-1'});
    container.read(pendingRepositoryRemovalProvider.notifier).clear('repo-1');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('repos:MacBook Pro'), findsOneWidget);
  });
}

class _RepositoriesStub extends ConsumerWidget {
  const _RepositoriesStub();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repositories = ref.watch(repositoriesProvider).value;
    final selected = ref.watch(selectedRepositoryProvider).value;
    return Scaffold(
      body: Column(
        children: [
          Text(
            repositories == null
                ? 'repos:loading'
                : 'repos:${repositories.isEmpty ? '(none)' : repositories.map((r) => r.name).join(', ')}',
          ),
          Text('selected:${selected?.name ?? 'none'}'),
          TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) =>
                    const RepositorySettingsScreen(repository: _repository),
              ),
            ),
            child: const Text('open-settings'),
          ),
        ],
      ),
    );
  }
}
