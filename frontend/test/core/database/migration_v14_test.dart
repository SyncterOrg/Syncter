import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';

/// The statements in go/internal/store/files.go, the Go side's own DDL.
List<String> _goFilesDdl() {
  final source = File('../go/internal/store/files.go').readAsStringSync();
  final match = RegExp(r'const filesSchema = `([\s\S]*?)`').firstMatch(source);
  expect(match, isNotNull, reason: 'filesSchema not found in files.go');
  return [
    for (final statement in match!.group(1)!.split(';'))
      if (statement.trim().isNotEmpty) statement.trim(),
  ];
}

/// Column layout of one table, as SQLite reports it.
Future<List<Map<String, Object?>>> _columns(
  AppDatabase db,
  String table,
) async {
  final rows = await db.customSelect('PRAGMA table_info("$table")').get();
  return [
    for (final row in rows)
      {
        'name': row.data['name'],
        'type': row.data['type'],
        'notnull': row.data['notnull'],
        'dflt_value': row.data['dflt_value'],
        'pk': row.data['pk'],
      },
  ];
}

const _filesTables = ['files_local_folders', 'files_transfer_jobs'];

void main() {
  test('a schema 13 database gains the Files tables at 14', () async {
    final schema = File('../go/internal/store/schema.sql').readAsStringSync();
    final executor = NativeDatabase.memory(
      setup: (raw) {
        for (final line in schema.split('\n')) {
          final stmt = line.trim();
          if (stmt.isEmpty || stmt.startsWith('--')) continue;
          // A version 13 database has no Files tables yet.
          if (_filesTables.any(stmt.contains)) continue;
          raw.execute(stmt);
        }
        raw.execute('PRAGMA user_version = 13');
      },
    );
    final db = AppDatabase.test(executor);
    addTearDown(db.close);

    final version = await db.customSelect('PRAGMA user_version').getSingle();
    expect(version.data.values.first, 14);

    final reference = AppDatabase.test(
      NativeDatabase.memory(
        setup: (raw) {
          for (final statement in _goFilesDdl()) {
            raw.execute(statement);
          }
        },
      ),
    );
    addTearDown(reference.close);

    for (final table in _filesTables) {
      expect(
        await _columns(db, table),
        await _columns(reference, table),
        reason: '$table must match go/internal/store/files.go',
      );
    }
  });

  test('a fresh database is created at 14', () async {
    final db = AppDatabase.test(NativeDatabase.memory());
    addTearDown(db.close);

    final version = await db.customSelect('PRAGMA user_version').getSingle();
    expect(version.data.values.first, 14);
    expect(db.schemaVersion, 14);
  });
}
