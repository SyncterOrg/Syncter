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

    // The syncter CLI writes the same file; without a busy timeout a concurrent
    // write fails with SQLITE_BUSY instead of waiting.
    return NativeDatabase.createInBackground(
      file,
      setup: (db) => db.execute('PRAGMA busy_timeout = 5000;'),
    );
  });
}
