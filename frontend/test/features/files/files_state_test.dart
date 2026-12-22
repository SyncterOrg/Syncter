import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart' hide Connection;
import 'package:syncter/src/features/connections/data/connection_service.dart';
import 'package:syncter/src/features/connections/domain/connection.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/files/application/files_preferences.dart';
import 'package:syncter/src/features/files/application/files_providers.dart';
import 'package:syncter/src/features/files/application/files_workspace.dart';
import 'package:syncter/src/features/files/application/place_sections.dart';
import 'package:syncter/src/features/files/data/files_preferences_store.dart';
import 'package:syncter/src/features/files/data/locations_service.dart';
import 'package:syncter/src/features/files/domain/file_selection.dart';
import 'package:syncter/src/features/files/domain/files_saved_state.dart';
import 'package:syncter/src/features/files/domain/folder_path.dart';
import 'package:syncter/src/features/files/domain/places.dart';
import 'package:syncter/src/features/files/presentation/files_format.dart';
import 'package:syncter/src/features/folder_sync/data/sync_pair_service.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_pair.dart';

import 'files_test_support.dart';

class _MemoryStore implements FilesPreferencesStore {
  _MemoryStore([this.stored]);

  String? stored;

  @override
  Future<String?> read() async => stored;

  @override
  Future<void> write(String json) async => stored = json;
}

FolderPath _path(String place, List<String> names) {
  return FolderPath([
    FolderRef(id: '$place/', title: place),
    for (final name in names) FolderRef(id: '$place/$name', title: name),
  ]);
}

ProviderContainer _container({
  FilesPreferencesStore? store,
  List<Override> extra = const [],
}) {
  final container = ProviderContainer(
    overrides: [
      filesPreferencesStoreProvider.overrideWithValue(store ?? _MemoryStore()),
      ...extra,
    ],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  group('places grouping', () {
    test('groups keep their order and empty groups are dropped', () {
      const item = PlaceItem(
        key: 'k',
        title: 'Docs',
        target: UnbrowsableTarget(),
      );

      final sections = groupPlaces({
        PlaceGroup.syncPairs: [item],
        PlaceGroup.thisDevice: [item],
        PlaceGroup.connections: const [],
        PlaceGroup.recent: [item],
      });

      expect(sections.map((s) => s.group), [
        PlaceGroup.recent,
        PlaceGroup.thisDevice,
        PlaceGroup.syncPairs,
      ]);
    });

    test('local keys become readable titles', () {
      expect(localPlaceTitle('documents'), 'Documents');
      expect(localPlaceTitle('pictures'), 'Pictures');
      expect(localPlaceTitle('custom'), 'custom');
    });

    test('place sections build from the engine and the app stores', () async {
      final database = AppDatabase.test(NativeDatabase.memory());
      addTearDown(database.close);
      final container = _container(
        extra: [
          repositoriesProvider.overrideWith(
            (ref) async => [_repository('r1', 'Work backup')],
          ),
          connectionServiceProvider.overrideWithValue(
            _FakeConnectionService(database, [
              _connection('remote-1', 'Work S3'),
            ]),
          ),
          syncPairServiceProvider.overrideWithValue(
            _FakeSyncPairService(database, [
              SyncPair(
                id: 'p1',
                repositoryId: 'r1',
                name: 'Docs',
                createdAt: DateTime(2026, 12, 19),
                updatedAt: DateTime(2026, 12, 19),
              ),
              SyncPair(
                id: 'p2',
                repositoryId: 'gone',
                name: 'Lost',
                createdAt: DateTime(2026, 12, 19),
                updatedAt: DateTime(2026, 12, 19),
              ),
            ]),
          ),
          locationsServiceProvider.overrideWithValue(
            LocationsService((method, payload) async {
              if (method == 'list') {
                return okEnvelope({
                  'locations': [
                    {
                      'id': 'local:home',
                      'kind': 'local',
                      'backend': 'local',
                      'capabilities': {'read': true},
                    },
                    {
                      'id': 'conn:0123456789abcdef',
                      'kind': 'conn',
                      'backend': 's3',
                      'capabilities': {'read': true},
                    },
                  ],
                  'needs_access': [
                    {'id': 'local:documents', 'root': '/Users/me/Documents'},
                  ],
                });
              }
              return okEnvelope({'id': 'conn:0123456789abcdef'});
            }),
          ),
        ],
      );

      final sections = await container.read(placeSectionsProvider.future);

      final byGroup = {for (final s in sections) s.group: s.items};
      final [home, documents] = byGroup[PlaceGroup.thisDevice]!;
      expect(home.title, 'Home');
      expect(documents.title, 'Documents');
      expect((documents.target as ClosedTarget).root, '/Users/me/Documents');
      final storage = byGroup[PlaceGroup.connections]!.single;
      expect(storage.title, 'Work S3');
      // The engine's own form: a place's top folder has no `/` at the end.
      expect(
        (storage.target as FolderTarget).path.locationId,
        'conn:0123456789abcdef',
      );
      expect(byGroup[PlaceGroup.backups]!.single.title, 'Work backup');
      // A pair whose repository is gone is left out, not shown broken.
      expect(byGroup[PlaceGroup.syncPairs]!.map((i) => i.title), ['Docs']);
      expect(byGroup.containsKey(PlaceGroup.favourites), isFalse);
      expect(byGroup.containsKey(PlaceGroup.recent), isFalse);
    });
  });

  group('Favourites and Recent', () {
    test('recent is most recent first, without repeats, capped', () async {
      final container = _container();
      final prefs = container.read(filesPreferencesProvider.notifier);
      await container.read(filesPreferencesProvider.future);

      for (var i = 0; i < recentFoldersLimit + 2; i++) {
        await prefs.recordRecent(_path('local:home', ['f$i']));
      }
      await prefs.recordRecent(_path('local:home', ['f5']));

      final recent = container
          .read(filesPreferencesProvider)
          .requireValue
          .recent;
      expect(recent, hasLength(recentFoldersLimit));
      expect(recent.first.current.title, 'f5');
      expect(recent.where((p) => p.current.title == 'f5'), hasLength(1));
    });

    test('a This device root is never recorded as Recent', () async {
      final container = _container();
      await container.read(filesPreferencesProvider.future);

      await container
          .read(filesPreferencesProvider.notifier)
          .recordRecent(FolderPath.thisDevice());

      expect(
        container.read(filesPreferencesProvider).requireValue.recent,
        isEmpty,
      );
    });

    test('unreadable saved state starts clean', () async {
      final container = _container(store: _MemoryStore('{not json'));

      final saved = await container.read(filesPreferencesProvider.future);

      expect(saved.recent, isEmpty);
      expect(saved.workspace, isNull);
    });
  });

  group('desktop tabs', () {
    test(
      'back and forward walk the history, and a new visit drops forward',
      () async {
        final container = _container();
        await container.read(filesPreferencesProvider.future);
        final tabs = container.read(filesWorkspaceControllerProvider.notifier);
        final p1 = _path('local:home', ['a']);
        final p2 = _path('local:home', ['a', 'b']);
        final p3 = _path('local:home', ['c']);

        tabs.open(p1);
        tabs.open(p2);
        tabs.back();
        expect(_pane(container).current, p1);
        tabs.forward();
        expect(_pane(container).current, p2);
        tabs.back();
        tabs.open(p3);

        final pane = _pane(container);
        expect(pane.current, p3);
        expect(pane.canGoForward, isFalse);
        expect(pane.history, [FolderPath.thisDevice(), p1, p3]);
      },
    );

    test('split view adds a second pane that navigates on its own', () async {
      final container = _container();
      await container.read(filesPreferencesProvider.future);
      final tabs = container.read(filesWorkspaceControllerProvider.notifier);
      final p1 = _path('local:home', ['a']);
      final p2 = _path('local:home', ['b']);

      tabs.open(p1);
      tabs.toggleSplit();
      tabs.focusPane(1);
      tabs.open(p2);

      final tab = container.read(filesWorkspaceControllerProvider).activeTab;
      expect(tab.split, isTrue);
      expect(tab.panes[0].current, p1);
      expect(tab.panes[1].current, p2);

      tabs.toggleSplit();
      expect(
        container.read(filesWorkspaceControllerProvider).activeTab.split,
        isFalse,
      );
    });

    test('closing the last tab keeps one tab open', () async {
      final container = _container();
      await container.read(filesPreferencesProvider.future);
      final tabs = container.read(filesWorkspaceControllerProvider.notifier);

      tabs.closeTab(0);

      expect(
        container.read(filesWorkspaceControllerProvider).tabs,
        hasLength(1),
      );
    });

    test('new tabs and closing keep the active tab in range', () async {
      final container = _container();
      await container.read(filesPreferencesProvider.future);
      final tabs = container.read(filesWorkspaceControllerProvider.notifier);

      tabs.openTab(_path('local:home', ['x']));
      tabs.openTab(_path('local:home', ['y']));
      tabs.closeTab(2);

      final workspace = container.read(filesWorkspaceControllerProvider);
      expect(workspace.tabs, hasLength(2));
      expect(workspace.active, 1);
    });

    test('every change is saved and restores at the next launch', () async {
      final store = _MemoryStore();
      final first = _container(store: store);
      await first.read(filesPreferencesProvider.future);
      final tabs = first.read(filesWorkspaceControllerProvider.notifier);
      tabs.open(_path('local:home', ['a']));
      tabs.openTab(_path('local:home', ['b']));
      await Future<void>.delayed(Duration.zero);

      final saved = FilesSavedState.fromJson(
        Map<String, dynamic>.from(jsonDecode(store.stored!) as Map),
      );
      expect(saved.workspace!.tabs, hasLength(2));

      final second = _container(store: store);
      await second.read(filesPreferencesProvider.future);
      second
          .read(filesWorkspaceControllerProvider.notifier)
          .restore(saved.workspace);

      final restored = second.read(filesWorkspaceControllerProvider);
      expect(restored.tabs, hasLength(2));
      expect(restored.active, 1);
      expect(restored.tabs.first.pane.current, _path('local:home', ['a']));
    });
  });

  group('selection', () {
    test(
      'toggle adds and removes; range selects between anchor and target',
      () {
        final ids = ['a', 'b', 'c', 'd'];
        var selection = const FileSelection().toggle('a');
        expect(selection.contains('a'), isTrue);

        selection = selection.toggle('a');
        expect(selection.isActive, isFalse);

        selection = const FileSelection().toggle('b').extendTo('d', ids);
        expect(selection.ids, {'b', 'c', 'd'});
      },
    );
  });

  group('formatting', () {
    test('sizes read like the designs', () {
      expect(formatFileSize(84 * 1000), '84 KB');
      expect(formatFileSize(2100 * 1000), '2.1 MB');
      expect(formatFileSize(480 * 1000 * 1000), '480 MB');
    });

    test('dates say Today and Yesterday, then day and month', () {
      final now = DateTime(2026, 12, 19, 12);
      expect(formatEntryDate(DateTime(2026, 12, 19, 8), now: now), 'Today');
      expect(formatEntryDate(DateTime(2026, 12, 18), now: now), 'Yesterday');
      expect(formatEntryDate(DateTime(2026, 12, 12), now: now), '12 Dec');
      expect(formatEntryDate(DateTime(2025, 12, 12), now: now), '12 Dec 2025');
    });

    test('phone subtitle is place, then parent folder', () {
      expect(folderSubtitle(['Work S3']), isNull);
      expect(folderSubtitle(['Work S3', 'projects']), 'Work S3');
      expect(
        folderSubtitle(['Work S3', 'projects', '2026']),
        'Work S3 · projects',
      );
    });
  });
}

FilesPane _pane(ProviderContainer container) =>
    container.read(filesWorkspaceControllerProvider).activeTab.pane;

RepositoryConfig _repository(String id, String name) =>
    RepositoryConfig(id: id, name: name, path: '/nonexistent/repo');

Connection _connection(String id, String name) => Connection(
  id: id,
  provider: 's3',
  displayName: name,
  rcloneConfig: '',
  createdAt: DateTime(2026, 12, 19),
  updatedAt: DateTime(2026, 12, 19),
);

class _FakeConnectionService extends ConnectionService {
  _FakeConnectionService(super.database, this._connections);

  final List<Connection> _connections;

  @override
  Future<List<Connection>> getAllConnections() async => _connections;
}

class _FakeSyncPairService extends SyncPairService {
  _FakeSyncPairService(super.database, this._pairs);

  final List<SyncPair> _pairs;

  @override
  Future<List<SyncPair>> all() async => _pairs;
}
