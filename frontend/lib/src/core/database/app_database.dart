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
  TextColumn get excludeJson => text().withDefault(const Constant('{}'))();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class Connections extends Table {
  TextColumn get id => text()();
  TextColumn get provider => text()();
  TextColumn get displayName => text()();
  TextColumn get rcloneConfig => text()();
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
  TextColumn get skippedJson => text().nullable()();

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
  TextColumn get networkConstraint =>
      text().withDefault(const Constant('any'))();
  BoolColumn get batteryAware => boolean().withDefault(const Constant(true))();
  BoolColumn get chargingOnly => boolean().withDefault(const Constant(false))();
  TextColumn get status => text().withDefault(const Constant('idle'))();
  BoolColumn get needsResync => boolean().withDefault(const Constant(false))();
  TextColumn get lastRunId => text().nullable()();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();
  TextColumn get excludeJson => text().withDefault(const Constant('{}'))();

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
  TextColumn get statsJson => text().withDefault(const Constant('{}'))();
  TextColumn get errorMessage => text().nullable()();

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
  TextColumn get resolution =>
      text().withDefault(const Constant('unresolved'))();
  IntColumn get resolvedAt => integer().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// The database on this device was written by a newer Syncter.
class NewerDatabaseException implements Exception {
  const NewerDatabaseException();

  static const _text = 'The database was written by a newer Syncter.';

  /// Whether [error] is this one. The database runs in its own isolate, which
  /// passes errors on wrapped.
  static bool isCauseOf(Object error) => error.toString().contains(_text);

  @override
  String toString() => _text;
}

/// The database on this device has an older schema than this Syncter opens.
class OlderDatabaseException implements Exception {
  const OlderDatabaseException();

  static const _text = 'The database has an older schema.';

  /// Whether [error] is this one, wrapped by the database's isolate or not.
  static bool isCauseOf(Object error) => error.toString().contains(_text);

  @override
  String toString() => _text;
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

  /// A transaction for "read, change, write back". It takes the write lock
  /// before the read, so a write by the engine or the CLI waits instead of
  /// being overwritten, and this one waits for theirs.
  Future<T> writeTransaction<T>(Future<T> Function() action) =>
      transaction(() async {
        await customStatement('DELETE FROM app_preferences WHERE 0');
        return action();
      });

  @override
  int get schemaVersion => 14;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (migrator) async {
      await migrator.createAll();
      // Not Drift tables: the Go store owns their rows.
      for (final statement in _filesStoreTables) {
        await customStatement(_oneLine(statement));
      }
      await into(syncSessions).insert(
        SyncSessionsCompanion.insert(
          id: const Value(1),
          serverUrl: RuntimeConfig.syncServerUrl,
        ),
      );
    },
    // Only a database of this schema version opens. Throwing here leaves any
    // other one as it is.
    onUpgrade: (_, from, to) async => throw from > to
        ? const NewerDatabaseException()
        : const OlderDatabaseException(),
  );
}

/// One line per statement, so the schema dump in go/internal/store/schema.sql
/// keeps its one-statement-per-line form.
String _oneLine(String statement) => statement
    .replaceAll(RegExp(r'\s+'), ' ')
    .replaceAll('( ', '(')
    .replaceAll(' )', ')');

/// The tables of the Files engine.
const _filesStoreTables = [
  '''CREATE TABLE files_local_folders (
	id        TEXT PRIMARY KEY,
	path      TEXT NOT NULL UNIQUE,
	added_at  TEXT NOT NULL
)''',
  '''CREATE TABLE files_transfer_jobs (
	seq           INTEGER PRIMARY KEY AUTOINCREMENT,
	id            TEXT NOT NULL UNIQUE,
	kind          TEXT NOT NULL,
	source        TEXT NOT NULL,
	dest          TEXT NOT NULL,
	state         TEXT NOT NULL,
	mode          TEXT NOT NULL DEFAULT '',
	bytes_done    INTEGER NOT NULL DEFAULT 0,
	bytes_total   INTEGER NOT NULL DEFAULT 0,
	items_done    INTEGER NOT NULL DEFAULT 0,
	items_total   INTEGER NOT NULL DEFAULT 0,
	current       TEXT NOT NULL DEFAULT '',
	cursor        TEXT NOT NULL DEFAULT '',
	policy        TEXT NOT NULL DEFAULT '',
	answer        TEXT NOT NULL DEFAULT '',
	clash_json    TEXT NOT NULL DEFAULT '',
	error_code    TEXT NOT NULL DEFAULT '',
	error_message TEXT NOT NULL DEFAULT '',
	created_at    TEXT NOT NULL,
	updated_at    TEXT NOT NULL
)''',
  '''CREATE TABLE files_pins (
	id          TEXT PRIMARY KEY,
	location    TEXT NOT NULL UNIQUE,
	kind        TEXT NOT NULL,
	cache_path  TEXT NOT NULL,
	pair_id     TEXT NOT NULL DEFAULT '',
	est_bytes   INTEGER NOT NULL DEFAULT 0,
	state       TEXT NOT NULL,
	job_id      TEXT NOT NULL DEFAULT '',
	created_at  TEXT NOT NULL,
	pinned_at   TEXT NOT NULL DEFAULT ''
)''',
  '''CREATE TABLE files_settings (
	key   TEXT PRIMARY KEY,
	value TEXT NOT NULL
)''',
  '''CREATE TABLE files_index_places (
	place    TEXT PRIMARY KEY,
	added_at TEXT NOT NULL
)''',
  '''CREATE TABLE files_name_index (
	place     TEXT NOT NULL,
	path      TEXT NOT NULL,
	parent    TEXT NOT NULL,
	location  TEXT NOT NULL,
	name      TEXT NOT NULL,
	is_folder INTEGER NOT NULL,
	PRIMARY KEY (place, path)
)''',
  'CREATE INDEX files_name_index_parent ON files_name_index (place, parent)',
  'CREATE INDEX files_name_index_name ON files_name_index (name COLLATE NOCASE)',
];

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
