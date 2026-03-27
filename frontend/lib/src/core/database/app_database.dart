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
  TextColumn get defaultCompression =>
      text().withDefault(const Constant(''))();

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

@DriftDatabase(tables: [Repositories, AppPreferences, SyncSessions])
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(_openConnection());

  @override
  int get schemaVersion => 2;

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
        await customStatement('''
          CREATE TABLE IF NOT EXISTS sync_sessions (
            id INTEGER NOT NULL PRIMARY KEY,
            server_url TEXT NOT NULL,
            token TEXT,
            user_id TEXT,
            email TEXT,
            expires_at INTEGER
          )
        ''');
        await customStatement(
          "INSERT OR IGNORE INTO sync_sessions (id, server_url) VALUES (1, 'http://localhost:8080')",
        );
      }
    },
  );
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