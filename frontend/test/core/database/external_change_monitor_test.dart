import 'dart:io';

import 'package:drift/drift.dart' show InsertMode;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/database/external_change_monitor.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late String path;
  late AppDatabase database;
  late AppDatabase other;
  late ExternalChangeMonitor monitor;
  late int changes;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('syncter-external-change');
    path = '${tempDir.path}/syncter.sqlite';
    database = AppDatabase.test(NativeDatabase(File(path)));
    // onCreate must run before a second connection opens the same file.
    await database.select(database.appPreferences).get();
    other = AppDatabase.test(NativeDatabase(File(path)));
    changes = 0;
    monitor = ExternalChangeMonitor(
      database: database,
      onDatabaseChanged: () => changes++,
    );
  });

  tearDown(() async {
    monitor.stop();
    await other.close();
    await database.close();
    await tempDir.delete(recursive: true);
  });

  test('the first check only records the baseline', () async {
    expect(await monitor.check(), isFalse);
    expect(changes, 0);
  });

  test('a write by another connection is reported exactly once', () async {
    expect(await monitor.check(), isFalse);

    await other
        .into(other.appPreferences)
        .insert(
          AppPreferencesCompanion.insert(key: 'external', value: '1'),
          mode: InsertMode.insertOrIgnore,
        );

    expect(await monitor.check(), isTrue);
    expect(changes, 1);

    expect(await monitor.check(), isFalse);
    expect(changes, 1);
  });

  test('progress of a scheduled job does not reload the whole app', () async {
    var running = true;
    var now = DateTime(2026);
    monitor = ExternalChangeMonitor(
      database: database,
      onDatabaseChanged: () => changes++,
      jobRuns: () => running,
      now: () => now,
    );
    final tables = <String>{};
    final updates = database.tableUpdates().listen(
      (change) => tables.addAll(change.map((update) => update.table)),
    );
    addTearDown(updates.cancel);
    var writes = 0;
    Future<void> progress() => other
        .into(other.appPreferences)
        .insert(
          AppPreferencesCompanion.insert(key: 'step${writes++}', value: ''),
        );

    await monitor.check();
    for (var i = 0; i < 3; i++) {
      await progress();
      now = now.add(const Duration(seconds: 2));
      await monitor.check();
    }
    expect(changes, 0);
    expect(tables, {'sync_jobs', 'sync_runs', 'sync_conflicts'});

    // A long job must not hide other changes until it ends.
    await progress();
    now = now.add(const Duration(minutes: 1));
    await monitor.check();
    expect(changes, 1);

    // The last write may come before the app knows that the job is over.
    await progress();
    await monitor.check();
    expect(changes, 1);
    running = false;
    await monitor.check();
    expect(changes, 2);
    await monitor.check();
    expect(changes, 2);
  });

  test('the monitored connection ignores its own writes', () async {
    expect(await monitor.check(), isFalse);

    await database
        .into(database.appPreferences)
        .insert(
          AppPreferencesCompanion.insert(key: 'own', value: '1'),
          mode: InsertMode.insertOrIgnore,
        );

    expect(await monitor.check(), isFalse);
    expect(changes, 0);
  });

  test('start/stop control the periodic timer', () async {
    monitor.start();
    monitor.start(); // no-op
    await monitor.check();
    monitor.stop();
    monitor.stop(); // no-op
    expect(changes, 0);
  });
}
