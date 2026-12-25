import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ffi/transfer_journal.dart';
import 'package:syncter/src/features/activity/application/pending_transfer_store.dart';
import 'package:syncter/src/features/dashboard/data/activity_ledger_service.dart';

void main() {
  late Directory folder;
  late AppDatabase database;
  late AppDatabase other;

  AppDatabase open() => AppDatabase.test(
    NativeDatabase.createInBackground(
      File('${folder.path}/syncter.sqlite'),
      // On Linux the profiler of a test run sends a signal about every
      // millisecond. Each one ends a sleep of SQLite, which still counts the
      // whole sleep: 25 seconds are over after a quarter of a second. This
      // value waits at least ten. A release build has no profiler.
      setup: (db) => db.execute('PRAGMA busy_timeout = 1000000;'),
    ),
  );

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('syncter-write');
    database = open();
    // The tables must exist before a second connection opens the same file.
    await database.select(database.appPreferences).get();
    other = open();
    await other.select(other.appPreferences).get();
  });

  tearDown(() async {
    await other.close();
    await database.close();
    await folder.delete(recursive: true);
  });

  test('two connections do not lose each other\'s activity entries', () async {
    await Future.wait([
      for (final (name, db) in [('one', database), ('two', other)])
        for (var i = 0; i < 20; i++)
          ActivityLedgerService(db).record(
            repositoryId: name,
            kind: 'backup',
            status: 'success',
            title: '$i',
            detail: '',
          ),
    ]);

    final ledger = ActivityLedgerService(database);
    expect(await ledger.recent('one'), hasLength(20));
    expect(await ledger.recent('two'), hasLength(20));
  });

  test('two transfers that pause together are both remembered', () async {
    final store = PendingTransferStore(
      database,
      supportDirectory: () async => folder,
    );
    await Future.wait([
      for (var i = 0; i < 5; i++)
        store.put(
          TransferRequest(id: '$i', kind: 'restore', repositoryId: 'repo'),
        ),
    ]);
    expect(await store.load(), hasLength(5));
  });
}
