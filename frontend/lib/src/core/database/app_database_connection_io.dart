import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

QueryExecutor openAppDatabaseConnection() {
  return LazyDatabase(() async {
    final directory = await getApplicationSupportDirectory();
    await directory.create(recursive: true);
    final file = File(p.join(directory.path, 'syncter.sqlite'));
    final legacyFile = File(p.join(directory.path, 'restic_client.sqlite'));

    if (!await file.exists() && await legacyFile.exists()) {
      try {
        await legacyFile.rename(file.path);
      } on FileSystemException {
        await legacyFile.copy(file.path);
      }
    }

    // The syncter CLI writes the same file; without a busy timeout a concurrent
    // write fails with SQLITE_BUSY instead of waiting.
    return NativeDatabase.createInBackground(
      file,
      setup: (db) => db.execute('PRAGMA busy_timeout = 5000;'),
    );
  });
}
