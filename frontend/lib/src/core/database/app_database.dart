import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/runtime_config.dart';
import 'app_database_connection.dart';

part 'app_database.g.dart';

class Repositories extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get path => text()();
  TextColumn get password => text()();
  TextColumn get rcloneConfig => text().nullable()();
  TextColumn get type => text().withDefault(const Constant('local'))();
  TextColumn get remoteName => text().withDefault(const Constant(''))();
  TextColumn get defaultCompression => text().withDefault(const Constant(''))();
  TextColumn get connectionId => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class Connections extends Table {
  TextColumn get id => text()();
  TextColumn get provider => text()();
  TextColumn get displayName => text()();
  TextColumn get rcloneConfig => text()();
  TextColumn get refreshToken => text().nullable()();
  IntColumn get tokenExpiresAt => integer().nullable()();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class AppPreferences extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column<Object>> get primaryKey => {key};
}

class SyncSessions extends Table {
  IntColumn get id => integer()();
  TextColumn get serverUrl => text()();
  TextColumn get token => text().nullable()();
  TextColumn get userId => text().nullable()();
  TextColumn get email => text().nullable()();
  IntColumn get expiresAt => integer().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class RepositorySnapshotRecords extends Table {
  @override
  String get tableName => 'repository_snapshot_store';

  TextColumn get repositoryId => text()();
  TextColumn get snapshotIdsFingerprint => text()();
  TextColumn get summariesJson => text()();
  TextColumn get statsJson => text()();
  IntColumn get lastFetchedAt => integer()();
  IntColumn get lastValidatedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {repositoryId};
}

class SnapshotDirectoryRecords extends Table {
  @override
  String get tableName => 'snapshot_directory_store';

  TextColumn get repositoryId => text()();
  TextColumn get snapshotId => text()();
  TextColumn get path => text()();
  TextColumn get treeId => text().nullable()();
  TextColumn get entriesJson => text()();
  IntColumn get lastFetchedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {repositoryId, snapshotId, path};
}

class SnapshotDirectoryTrees extends Table {
  @override
  String get tableName => 'snapshot_directory_tree_store';

  TextColumn get repositoryId => text()();
  TextColumn get treeId => text()();
  TextColumn get entriesJson => text()();
  IntColumn get lastFetchedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {repositoryId, treeId};
}

class RepositoryStatsRecords extends Table {
  @override
  String get tableName => 'repository_stats_store';

  TextColumn get repositoryId => text()();
  // Packed (deduplicated) storage size in bytes.
  IntColumn get totalSizeBytes => integer().withDefault(const Constant(0))();
  // Number of files in the latest snapshot.
  IntColumn get totalFileCount => integer().withDefault(const Constant(0))();
  // Number of pack blobs on disk.
  IntColumn get totalBlobCount => integer().withDefault(const Constant(0))();
  // Total number of snapshots.
  IntColumn get snapshotsCount => integer().withDefault(const Constant(0))();
  // Approximate uncompressed data added across all snapshots.
  IntColumn get totalUncompressedSizeBytes =>
      integer().withDefault(const Constant(0))();
  // Compression space saving percentage (0 if unavailable).
  RealColumn get compressionSpaceSaving =>
      real().withDefault(const Constant(0.0))();
  // Compression ratio (0 if unavailable).
  RealColumn get compressionRatio => real().withDefault(const Constant(0.0))();
  // When these stats were last computed from Go FFI.
  IntColumn get fetchedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {repositoryId};
}

class SyncJobs extends Table {
  TextColumn get id => text()();
  TextColumn get repositoryId => text()();
  TextColumn get syncMode => text().withDefault(const Constant('backup'))();
  TextColumn get triggerType =>
      text().withDefault(const Constant('onChange'))();
  TextColumn get status => text().withDefault(const Constant('queued'))();
  RealColumn get progress => real().withDefault(const Constant(0))();
  IntColumn get filesChecked => integer().withDefault(const Constant(0))();
  IntColumn get filesChanged => integer().withDefault(const Constant(0))();
  IntColumn get bytesTransferred => integer().withDefault(const Constant(0))();
  TextColumn get snapshotId => text().nullable()();
  TextColumn get errorMessage => text().nullable()();
  IntColumn get retryCount => integer().withDefault(const Constant(0))();
  IntColumn get startedAt => integer().nullable()();
  IntColumn get finishedAt => integer().nullable()();
  IntColumn get createdAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DataClassName('SyncPairRecord')
@TableIndex(name: 'sync_pairs_repository_id', columns: {#repositoryId})
class SyncPairs extends Table {
  TextColumn get id => text()();
  TextColumn get repositoryId => text()();
  TextColumn get name => text()();
  TextColumn get sourcesJson => text().withDefault(const Constant('[]'))();
  TextColumn get destinationsJson => text().withDefault(const Constant('[]'))();
  TextColumn get mode => text().withDefault(const Constant('copy'))();
  BoolColumn get enabled => boolean().withDefault(const Constant(true))();
  BoolColumn get includeSourceFolder =>
      boolean().withDefault(const Constant(true))();
  TextColumn get destinationPrefix => text().withDefault(const Constant(''))();
  TextColumn get filtersJson => text().withDefault(const Constant('[]'))();
  TextColumn get scheduleType => text().withDefault(const Constant('manual'))();
  IntColumn get intervalMinutes => integer().withDefault(const Constant(30))();
  IntColumn get debounceSeconds => integer().withDefault(const Constant(5))();
  TextColumn get conflictPolicy => text().withDefault(const Constant('ask'))();
  TextColumn get conflictSuffix =>
      text().withDefault(const Constant('.syncter-conflict'))();
  IntColumn get maxDeleteCount => integer().withDefault(const Constant(100))();
  RealColumn get maxDeletePercent => real().withDefault(const Constant(10.0))();
  BoolColumn get trashEnabled => boolean().withDefault(const Constant(true))();
  TextColumn get trashPath =>
      text().withDefault(const Constant('_syncter-trash'))();
  IntColumn get trashRetentionDays =>
      integer().withDefault(const Constant(30))();
  TextColumn get encryptionMode =>
      text().withDefault(const Constant('required'))();
  TextColumn get cryptKeyId => text().nullable()();
  TextColumn get networkConstraint =>
      text().withDefault(const Constant('any'))();
  BoolColumn get batteryAware => boolean().withDefault(const Constant(true))();
  BoolColumn get chargingOnly => boolean().withDefault(const Constant(false))();
  TextColumn get status => text().withDefault(const Constant('idle'))();
  BoolColumn get needsResync => boolean().withDefault(const Constant(false))();
  TextColumn get lastRunId => text().nullable()();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DataClassName('SyncPairTombstoneRecord')
class SyncPairTombstones extends Table {
  TextColumn get id => text()();
  IntColumn get deletedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DataClassName('SyncRunRecord')
@TableIndex(name: 'sync_runs_pair_id', columns: {#pairId})
class SyncRuns extends Table {
  TextColumn get id => text()();
  TextColumn get pairId => text()();
  TextColumn get triggerType => text().withDefault(const Constant('manual'))();
  TextColumn get mode => text().withDefault(const Constant('copy'))();
  BoolColumn get dryRun => boolean().withDefault(const Constant(false))();
  TextColumn get status => text().withDefault(const Constant('queued'))();
  IntColumn get startedAt => integer()();
  IntColumn get finishedAt => integer().nullable()();
  IntColumn get heartbeatAt => integer().nullable()();
  IntColumn get attempt => integer().withDefault(const Constant(1))();
  TextColumn get statsJson => text().withDefault(const Constant('{}'))();
  TextColumn get errorMessage => text().nullable()();
  TextColumn get logPath => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DataClassName('SyncConflictRecord')
@TableIndex(name: 'sync_conflicts_pair_id', columns: {#pairId})
class SyncConflicts extends Table {
  TextColumn get id => text()();
  TextColumn get pairId => text()();
  TextColumn get runId => text()();
  TextColumn get path => text()();
  TextColumn get localMetaJson => text().withDefault(const Constant('{}'))();
  TextColumn get remoteMetaJson => text().withDefault(const Constant('{}'))();
  TextColumn get resolution =>
      text().withDefault(const Constant('unresolved'))();
  IntColumn get resolvedAt => integer().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DriftDatabase(
  tables: [
    Repositories,
    AppPreferences,
    SyncSessions,
    RepositorySnapshotRecords,
    SnapshotDirectoryRecords,
    SnapshotDirectoryTrees,
    RepositoryStatsRecords,
    SyncJobs,
    Connections,
    SyncPairs,
    SyncPairTombstones,
    SyncRuns,
    SyncConflicts,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(_openConnection());

  /// In-memory database for widget/unit tests.
  @visibleForTesting
  AppDatabase.test(super.e);

  @override
  int get schemaVersion => 11;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (migrator) async {
      await migrator.createAll();
      await into(syncSessions).insert(
        SyncSessionsCompanion.insert(
          id: const Value(1),
          serverUrl: RuntimeConfig.syncServerUrl,
        ),
      );
    },
    onUpgrade: (migrator, from, to) async {
      if (from < 2) {
        await migrator.createTable(syncSessions);
        await into(syncSessions).insert(
          SyncSessionsCompanion.insert(
            id: const Value(1),
            serverUrl: RuntimeConfig.syncServerUrl,
          ),
          mode: InsertMode.insertOrIgnore,
        );
      }
      if (from < 3) {
        final repositoryColumns = await _getColumnNames('repositories');

        if (!repositoryColumns.contains('rclone_config')) {
          await migrator.addColumn(repositories, repositories.rcloneConfig);
        }
        if (!repositoryColumns.contains('type')) {
          await migrator.addColumn(repositories, repositories.type);
        }
        if (!repositoryColumns.contains('remote_name')) {
          await migrator.addColumn(repositories, repositories.remoteName);
        }
        if (!repositoryColumns.contains('default_compression')) {
          await migrator.addColumn(
            repositories,
            repositories.defaultCompression,
          );
        }
      }
      if (from < 4) {
        await migrator.createTable(repositorySnapshotRecords);
        await migrator.createTable(snapshotDirectoryRecords);
      }
      if (from < 5) {
        await migrator.createTable(repositoryStatsRecords);
      }
      if (from < 6) {
        // Rename tables from the old *_cache(s) names to *_store.
        // Only needed when the old names were created by an earlier migration
        // run; fresh upgrades from v1-v3 will have the tables under the new
        // names already (migrator.createTable uses the current tableName).
        final tableNames = await _getTableNames();
        if (tableNames.contains('repository_snapshot_caches')) {
          await customStatement(
            'ALTER TABLE repository_snapshot_caches RENAME TO repository_snapshot_store',
          );
        }
        if (tableNames.contains('snapshot_directory_caches')) {
          await customStatement(
            'ALTER TABLE snapshot_directory_caches RENAME TO snapshot_directory_store',
          );
        }
        if (tableNames.contains('repository_stats_cache')) {
          await customStatement(
            'ALTER TABLE repository_stats_cache RENAME TO repository_stats_store',
          );
        }
      }
      if (from < 7) {
        final tableNames = await _getTableNames();
        if (!tableNames.contains('snapshot_directory_tree_store')) {
          await migrator.createTable(snapshotDirectoryTrees);
        }

        final directoryColumns = await _getColumnNames(
          'snapshot_directory_store',
        );
        if (!directoryColumns.contains('tree_id')) {
          await migrator.addColumn(
            snapshotDirectoryRecords,
            snapshotDirectoryRecords.treeId,
          );
        }

        // Rebuild cached metadata under the new path->tree and tree->entries
        // model. Repository definitions and auth/session data are preserved.
        await customStatement('DELETE FROM repository_snapshot_store');
        await customStatement('DELETE FROM snapshot_directory_store');
        await customStatement('DELETE FROM snapshot_directory_tree_store');
        await customStatement('DELETE FROM repository_stats_store');
      }
      if (from < 8) {
        await migrator.createTable(syncJobs);
      }
      if (from < 9) {
        await migrator.createTable(connections);
        await migrator.addColumn(repositories, repositories.connectionId);
      }
      if (from < 10) {
        await migrator.createTable(syncPairs);
        await migrator.createTable(syncRuns);
        await migrator.createTable(syncConflicts);
        await migrator.createIndex(syncPairsRepositoryId);
        await migrator.createIndex(syncRunsPairId);
        await migrator.createIndex(syncConflictsPairId);
      }
      if (from < 11) {
        await migrator.createTable(syncPairTombstones);
      }
    },
  );

  Future<Set<String>> _getColumnNames(String tableName) async {
    final rows = await customSelect('PRAGMA table_info("$tableName")').get();
    return rows.map((row) => row.data['name']).whereType<String>().toSet();
  }

  Future<Set<String>> _getTableNames() async {
    final rows = await customSelect(
      "SELECT name FROM sqlite_master WHERE type='table'",
    ).get();
    return rows.map((row) => row.data['name']).whereType<String>().toSet();
  }
}

QueryExecutor _openConnection() {
  return openAppDatabaseConnection();
}

AppDatabase? _sharedDatabase;
int _sharedDatabaseUsers = 0;

/// Returns this isolate's shared database, opening it on first use.
///
/// On iOS the folder-sync background task runs in the UI isolate. Two
/// [AppDatabase] instances there would race on the same SQLite file, so the
/// UI provider and the task share one connection. Pair every call with
/// [releaseAppDatabase].
AppDatabase acquireAppDatabase() {
  _sharedDatabaseUsers++;
  return _sharedDatabase ??= AppDatabase();
}

/// Releases a database from [acquireAppDatabase]; the last user closes it.
Future<void> releaseAppDatabase() async {
  if (_sharedDatabaseUsers > 1) {
    _sharedDatabaseUsers--;
    return;
  }
  final database = _sharedDatabase;
  _sharedDatabase = null;
  _sharedDatabaseUsers = 0;
  await database?.close();
}

final appDatabaseProvider = Provider<AppDatabase>((ref) {
  final database = acquireAppDatabase();
  ref.onDispose(releaseAppDatabase);
  return database;
});
