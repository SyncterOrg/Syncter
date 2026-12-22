import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/features/backup/data/pending_backup_store.dart';

const _key = 'backup_queue_pending_v1';

void main() {
  late AppDatabase database;
  late PendingBackupStore store;
  const request = BackupRequest(sources: ['/data'], backupId: '');

  setUp(() {
    database = AppDatabase.test(NativeDatabase.memory());
    store = PendingBackupStore(database);
  });

  tearDown(() => database.close());

  Future<String?> stored() async {
    final row = await (database.select(
      database.appPreferences,
    )..where((t) => t.key.equals(_key))).getSingleOrNull();
    return row?.value;
  }

  Future<void> storeRaw(String value) => database
      .into(database.appPreferences)
      .insertOnConflictUpdate(
        AppPreferencesCompanion.insert(key: _key, value: value),
      );

  test('the list is stored under its key, with repository_id', () async {
    await store.put(
      const PendingBackup(
        id: 'job-1',
        repositoryId: 'repo-1',
        request: request,
      ),
    );

    final entries = jsonDecode((await stored())!) as List;
    expect(entries.single, containsPair('repository_id', 'repo-1'));
  });

  test(
    'an unreadable entry is dropped and the list is saved without it',
    () async {
      final valid = const PendingBackup(
        id: 'job-1',
        repositoryId: 'repo-1',
        request: request,
      ).toJson();
      // An entry the app cannot read must not stay in the list for good.
      await storeRaw(
        jsonEncode([
          valid,
          {'repository_id': 'repo-2'},
        ]),
      );

      final loaded = await store.load();

      expect(loaded.map((e) => e.id), ['job-1']);
      expect(jsonDecode((await stored())!) as List, hasLength(1));
    },
  );

  test('a list that is not JSON is dropped', () async {
    await storeRaw('not json');

    expect(await store.load(), isEmpty);
    expect(await stored(), isNull);
  });

  // Each write reads the whole list, so concurrent writes must run one after
  // another or they overwrite each other.
  test('concurrent puts all survive', () async {
    await Future.wait([
      for (var i = 0; i < 12; i++)
        store.put(
          PendingBackup(id: 'job-$i', repositoryId: 'repo-1', request: request),
        ),
    ]);

    final loaded = await store.load();

    expect(loaded.map((e) => e.id).toSet(), {
      for (var i = 0; i < 12; i++) 'job-$i',
    });
  });

  test('a remove issued after a put of the same entry wins', () async {
    const entry = PendingBackup(
      id: 'job-1',
      repositoryId: 'repo-1',
      request: request,
    );

    await Future.wait([store.put(entry), store.remove(entry.id)]);

    expect(await store.load(), isEmpty);
  });
}
