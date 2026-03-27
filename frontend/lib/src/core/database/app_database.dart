import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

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
  String get tableName => 'repository_snapshot_caches';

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
  String get tableName => 'snapshot_directory_caches';

  TextColumn get repositoryId => text()();
  TextColumn get snapshotId => text()();
  TextColumn get path => text()();
  TextColumn get entriesJson => text()();
  IntColumn get lastFetchedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {repositoryId, snapshotId, path};
}

@DriftDatabase(
  tables: [
    Repositories,
    AppPreferences,
    SyncSessions,
    RepositorySnapshotRecords,
    SnapshotDirectoryRecords,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(_openConnection());

  @override
  int get schemaVersion => 4;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (migrator) async {
      await migrator.createAll();
      await customStatement(
        "INSERT INTO sync_sessions (id, server_url) VALUES (1, 'http://localhost:8080')",
      );
    },
    onUpgrade: (migrator, from, to) async {
      if (from < 2) {
        await migrator.createTable(syncSessions);
        await customStatement(
          "INSERT OR IGNORE INTO sync_sessions (id, server_url) VALUES (1, 'http://localhost:8080')",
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
    },
  );

  Future<Set<String>> _getColumnNames(String tableName) async {
    final rows = await customSelect('PRAGMA table_info("$tableName")').get();
    return rows.map((row) => row.data['name']).whereType<String>().toSet();
  }
}

QueryExecutor _openConnection() {
  return LazyDatabase(() async {
    final directory = await getApplicationSupportDirectory();
    await directory.create(recursive: true);
    final file = File(p.join(directory.path, 'restic_client.sqlite'));
    return NativeDatabase.createInBackground(file);
  });
}

final appDatabaseProvider = Provider<AppDatabase>((ref) {
  final database = AppDatabase();
  ref.onDispose(database.close);
  return database;
});
