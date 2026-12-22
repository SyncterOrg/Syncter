import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';

const _v12Repositories = '''
CREATE TABLE "repositories" (
  "id" TEXT NOT NULL,
  "name" TEXT NOT NULL,
  "path" TEXT NOT NULL,
  "password" TEXT NOT NULL,
  "rclone_config" TEXT NULL,
  "type" TEXT NOT NULL DEFAULT 'local',
  "remote_name" TEXT NOT NULL DEFAULT '',
  "default_compression" TEXT NOT NULL DEFAULT '',
  "connection_id" TEXT NULL,
  PRIMARY KEY ("id")
);
''';

const _v12SyncPairs = '''
CREATE TABLE "sync_pairs" (
  "id" TEXT NOT NULL,
  "repository_id" TEXT NOT NULL,
  "name" TEXT NOT NULL,
  "sources_json" TEXT NOT NULL DEFAULT '[]',
  "destinations_json" TEXT NOT NULL DEFAULT '[]',
  "mode" TEXT NOT NULL DEFAULT 'copy',
  "enabled" INTEGER NOT NULL DEFAULT 1 CHECK ("enabled" IN (0, 1)),
  "include_source_folder" INTEGER NOT NULL DEFAULT 1 CHECK ("include_source_folder" IN (0, 1)),
  "destination_prefix" TEXT NOT NULL DEFAULT '',
  "filters_json" TEXT NOT NULL DEFAULT '[]',
  "schedule_type" TEXT NOT NULL DEFAULT 'manual',
  "interval_minutes" INTEGER NOT NULL DEFAULT 30,
  "debounce_seconds" INTEGER NOT NULL DEFAULT 5,
  "conflict_policy" TEXT NOT NULL DEFAULT 'ask',
  "conflict_suffix" TEXT NOT NULL DEFAULT '.syncter-conflict',
  "max_delete_count" INTEGER NOT NULL DEFAULT 100,
  "max_delete_percent" REAL NOT NULL DEFAULT 10.0,
  "trash_enabled" INTEGER NOT NULL DEFAULT 1 CHECK ("trash_enabled" IN (0, 1)),
  "trash_path" TEXT NOT NULL DEFAULT '_syncter-trash',
  "trash_retention_days" INTEGER NOT NULL DEFAULT 30,
  "encryption_mode" TEXT NOT NULL DEFAULT 'required',
  "crypt_key_id" TEXT NULL,
  "network_constraint" TEXT NOT NULL DEFAULT 'any',
  "battery_aware" INTEGER NOT NULL DEFAULT 1 CHECK ("battery_aware" IN (0, 1)),
  "charging_only" INTEGER NOT NULL DEFAULT 0 CHECK ("charging_only" IN (0, 1)),
  "status" TEXT NOT NULL DEFAULT 'idle',
  "needs_resync" INTEGER NOT NULL DEFAULT 0 CHECK ("needs_resync" IN (0, 1)),
  "last_run_id" TEXT NULL,
  "created_at" INTEGER NOT NULL,
  "updated_at" INTEGER NOT NULL,
  PRIMARY KEY ("id")
);
''';

void main() {
  test('a schema 12 database upgrades to 13 and keeps rows', () async {
    final executor = NativeDatabase.memory(
      setup: (raw) {
        raw.execute(_v12Repositories);
        raw.execute(_v12SyncPairs);
        raw.execute(
          "INSERT INTO repositories (id, name, path, password) "
          "VALUES ('repo-1', 'Backup', '/srv/backup', '')",
        );
        raw.execute(
          "INSERT INTO sync_pairs (id, repository_id, name, created_at, updated_at) "
          "VALUES ('pair-1', 'repo-1', 'Nightly', 1000, 1000)",
        );
        raw.execute('PRAGMA user_version = 12');
      },
    );
    final db = AppDatabase.test(executor);
    addTearDown(db.close);

    final repo = await db.select(db.repositories).getSingle();
    expect(repo.id, 'repo-1');
    expect(repo.excludeJson, '{}');
    final pair = await db.select(db.syncPairs).getSingle();
    expect(pair.id, 'pair-1');
    expect(pair.excludeJson, '{}');
    final version = await db.customSelect('PRAGMA user_version').getSingle();
    expect(version.data.values.first, 14);

    const rules =
        '{"entries":[{"kind":"pattern","value":"*.tmp"}],"follow_gitignore":true,"follow_stignore":null}';
    await (db.update(db.repositories)..where((t) => t.id.equals('repo-1')))
        .write(RepositoriesCompanion(excludeJson: Value(rules)));
    final updated = await db.select(db.repositories).getSingle();
    expect(updated.excludeJson, rules);
  });

  test('a schema 12 database that already has exclude_json upgrades once', () async {
    final executor = NativeDatabase.memory(
      setup: (raw) {
        raw.execute(
          _v12Repositories.replaceFirst(
            'PRIMARY KEY ("id")',
            '"exclude_json" TEXT NOT NULL DEFAULT \'{}\', PRIMARY KEY ("id")',
          ),
        );
        raw.execute(
          _v12SyncPairs.replaceFirst(
            'PRIMARY KEY ("id")',
            '"exclude_json" TEXT NOT NULL DEFAULT \'{}\', PRIMARY KEY ("id")',
          ),
        );
        raw.execute(
          "INSERT INTO repositories (id, name, path, password, exclude_json) "
          "VALUES ('repo-1', 'Backup', '/srv/backup', '', '{\"entries\":[]}')",
        );
        raw.execute('PRAGMA user_version = 12');
      },
    );
    final db = AppDatabase.test(executor);
    addTearDown(db.close);

    final repo = await db.select(db.repositories).getSingle();
    expect(repo.excludeJson, '{"entries":[]}');
    final version = await db.customSelect('PRAGMA user_version').getSingle();
    expect(version.data.values.first, 14);
  });

  test('Dart reads a schema 13 row written with the Go store layout', () async {
    final schema = File('../go/internal/store/schema.sql').readAsStringSync();
    const rules =
        '{"entries":[{"kind":"path","value":"/Users/me/Videos/raw"},{"kind":"pattern","value":"*.tmp"}],"follow_gitignore":true,"follow_stignore":false}';
    final executor = NativeDatabase.memory(
      setup: (raw) {
        for (final line in schema.split('\n')) {
          final stmt = line.trim();
          if (stmt.isEmpty || stmt.startsWith('--')) continue;
          raw.execute(stmt);
        }
        raw.execute('PRAGMA user_version = 13');
        raw.execute(
          "INSERT INTO repositories (id, name, path, password, exclude_json) "
          "VALUES ('go-repo', 'Backup', '/srv/backup', '', "
          "'$rules')",
        );
        raw.execute(
          "INSERT INTO sync_pairs (id, repository_id, name, created_at, updated_at, exclude_json) "
          "VALUES ('go-pair', 'go-repo', 'Nightly', 1000, 1000, "
          "'$rules')",
        );
      },
    );
    final db = AppDatabase.test(executor);
    addTearDown(db.close);
    final repo = await db.select(db.repositories).getSingle();
    expect(repo.excludeJson, rules);
    final pair = await db.select(db.syncPairs).getSingle();
    expect(pair.excludeJson, rules);
    final version = await db.customSelect('PRAGMA user_version').getSingle();
    expect(version.data.values.first, 14);
  });
}
