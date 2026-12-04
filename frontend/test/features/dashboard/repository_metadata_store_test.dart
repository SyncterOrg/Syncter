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
}
