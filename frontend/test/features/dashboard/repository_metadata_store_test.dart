import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/features/dashboard/data/repository_metadata_cache_service.dart';

void main() {
  test(
    'an empty payload reuses a stored tree and never stores a blank one',
    () async {
      final database = AppDatabase.test(NativeDatabase.memory());
      addTearDown(database.close);
      final store = RepositoryMetadataStore(database);

      // First backup: the tree arrives with its entries.
      await store.writeDirectoryEntriesBatch('repo', 'snap1', {
        '/docs': const StoredDirectoryEntries(
          treeId: 'tree-a',
          entriesJson: '[{"name":"a.txt","type":"file","size":1}]',
        ),
      });
      // Next backup: same tree, entries left out; plus a tree never stored.
      await store.writeDirectoryEntriesBatch('repo', 'snap2', {
        '/docs': const StoredDirectoryEntries(
          treeId: 'tree-a',
          entriesJson: '',
        ),
        '/new': const StoredDirectoryEntries(treeId: 'tree-b', entriesJson: ''),
      });

      final docs = await store.readDirectoryEntries('repo', 'snap2', '/docs');
      expect(docs, [
        {'name': 'a.txt', 'type': 'file', 'size': 1},
      ]);
      // Not stored: the browser lists it live instead of showing it empty.
      expect(await store.readDirectoryEntries('repo', 'snap2', '/new'), isNull);
    },
  );

  test(
    'versions with more folders than one statement can name are pruned',
    () async {
      final database = AppDatabase.test(NativeDatabase.memory());
      addTearDown(database.close);
      final store = RepositoryMetadataStore(database);
      Map<String, StoredDirectoryEntries> folders(String name, int count) => {
        for (var i = 0; i < count; i++)
          '/$name/$i': StoredDirectoryEntries(
            treeId: '$name-$i',
            entriesJson: '[{"name":"a.txt","type":"file","size":1}]',
          ),
      };
      await store.writeDirectoryEntriesBatch(
        'repo',
        'old',
        folders('big', 33000),
      );
      await store.writeDirectoryEntriesBatch('repo', 'new', {
        ...folders('small', 2),
        // A folder that both versions have.
        '/big/0': const StoredDirectoryEntries(
          treeId: 'big-0',
          entriesJson: '',
        ),
      });
      await store.writeDirectoryEntriesBatch('other', 'old', folders('big', 1));

      await store.pruneSnapshotDirectoryEntries('repo', ['new']);

      final left = await database.select(database.snapshotDirectoryTrees).get();
      expect(
        {for (final tree in left) '${tree.repositoryId} ${tree.treeId}'},
        {'repo small-0', 'repo small-1', 'repo big-0', 'other big-0'},
      );
      expect(
        await store.readDirectoryEntries('repo', 'new', '/big/0'),
        hasLength(1),
      );
      expect(await store.readDirectoryEntries('repo', 'old', '/big/1'), isNull);
    },
  );
}
