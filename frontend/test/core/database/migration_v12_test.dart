import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart' hide SyncJob;
import 'package:syncter/src/features/sync/domain/sync_types.dart';

/// Schema v11 sync_jobs as shipped before the skipped-files column.
const _v11SyncJobs = '''
CREATE TABLE "sync_jobs" (
  "id" TEXT NOT NULL,
  "repository_id" TEXT NOT NULL,
  "sync_mode" TEXT NOT NULL DEFAULT 'backup',
  "trigger_type" TEXT NOT NULL DEFAULT 'onChange',
  "status" TEXT NOT NULL DEFAULT 'queued',
  "progress" REAL NOT NULL DEFAULT 0.0,
  "files_checked" INTEGER NOT NULL DEFAULT 0,
  "files_changed" INTEGER NOT NULL DEFAULT 0,
  "bytes_transferred" INTEGER NOT NULL DEFAULT 0,
  "snapshot_id" TEXT NULL,
  "error_message" TEXT NULL,
  "retry_count" INTEGER NOT NULL DEFAULT 0,
  "started_at" INTEGER NULL,
  "finished_at" INTEGER NULL,
  "created_at" INTEGER NOT NULL,
  PRIMARY KEY ("id")
);
''';

void main() {
  test('a schema 11 database upgrades and keeps its jobs', () async {
    final executor = NativeDatabase.memory(
      setup: (raw) {
        raw.execute(_v11SyncJobs);
        raw.execute(
          "INSERT INTO sync_jobs (id, repository_id, status, created_at) "
          "VALUES ('old-job', 'repo-1', 'done', 1700000000000)",
        );
        raw.execute('PRAGMA user_version = 11');
      },
    );
    final db = AppDatabase.test(executor);
    addTearDown(db.close);

    final old = await db.select(db.syncJobs).getSingle();
    expect(old.id, 'old-job');
    expect(old.repositoryId, 'repo-1');
    expect(old.skippedJson, isNull);
    final version = await db.customSelect('PRAGMA user_version').getSingle();
    expect(version.data.values.first, 14);

    const report =
        '{"skipped_count":1,"skipped":[{"path":"/data/locked","reason":"permission"}],"empty_sources":["/data/empty"]}';
    await (db.update(db.syncJobs)..where((t) => t.id.equals('old-job'))).write(
      SyncJobsCompanion(skippedJson: const Value(report)),
    );
    final updated = await db.select(db.syncJobs).getSingle();
    expect(updated.skippedJson, report);
  });

  test(
    'a version 11 database that already has skipped_json upgrades once',
    () async {
      final executor = NativeDatabase.memory(
        setup: (raw) {
          raw.execute(
            _v11SyncJobs.replaceFirst(
              'PRIMARY KEY ("id")',
              '"skipped_json" TEXT NULL, PRIMARY KEY ("id")',
            ),
          );
          raw.execute(
            "INSERT INTO sync_jobs (id, repository_id, status, created_at, skipped_json) "
            "VALUES ('old-job', 'repo-1', 'done', 1700000000000, "
            "'{\"skipped_count\":1,\"skipped\":[],\"empty_sources\":[]}')",
          );
          raw.execute('PRAGMA user_version = 11');
        },
      );
      final db = AppDatabase.test(executor);
      addTearDown(db.close);

      final old = await db.select(db.syncJobs).getSingle();
      expect(old.skippedJson, contains('"skipped_count":1'));
      final version = await db.customSelect('PRAGMA user_version').getSingle();
      expect(version.data.values.first, 14);
    },
  );

  test('Dart reads a schema 12 row written with the Go store layout', () async {
    final schema = File('../go/internal/store/schema.sql').readAsStringSync();
    final executor = NativeDatabase.memory(
      setup: (raw) {
        for (final line in schema.split('\n')) {
          final stmt = line.trim();
          if (stmt.isEmpty || stmt.startsWith('--')) continue;
          raw.execute(stmt);
        }
        raw.execute('PRAGMA user_version = 12');
        raw.execute(
          "INSERT INTO sync_jobs "
          "(id, repository_id, status, created_at, skipped_json) VALUES "
          "('go-job', 'repo-1', 'done', 1700000000000, "
          "'{\"skipped_count\":1,\"skipped\":[{\"path\":\"/data/locked\",\"reason\":\"permission\"}],\"empty_sources\":[\"/data/empty\"]}')",
        );
      },
    );
    final db = AppDatabase.test(executor);
    addTearDown(db.close);
    final row = await db.select(db.syncJobs).getSingle();
    expect(row.id, 'go-job');
    final job = SyncJob.fromMap({
      'id': row.id,
      'repository_id': row.repositoryId,
      'sync_mode': row.syncMode,
      'trigger_type': row.triggerType,
      'status': row.status,
      'created_at': row.createdAt,
      'skipped_json': row.skippedJson,
    });
    expect(job.status, SyncJobStatus.done);
    expect(job.skippedCount, 1);
    expect(job.hasSkippedFiles, isTrue);
    expect(job.skipped.single.path, '/data/locked');
    expect(job.skipped.single.reason, 'permission');
    expect(job.emptySources, ['/data/empty']);
  });
}
