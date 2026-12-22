import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/app_icons.dart';
import 'package:syncter/src/core/widgets/tone/tone_progress.dart';
import 'package:syncter/src/core/widgets/tone/tone_tokens.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/files/application/backup_places.dart';
import 'package:syncter/src/features/files/application/files_providers.dart';
import 'package:syncter/src/features/files/application/sync_pair_place.dart';
import 'package:syncter/src/features/files/application/place_sections.dart';
import 'package:syncter/src/features/files/data/files_preferences_store.dart';
import 'package:syncter/src/features/files/data/locations_service.dart';
import 'package:syncter/src/features/files/data/name_index_service.dart';
import 'package:syncter/src/features/files/data/pins_service.dart';
import 'package:syncter/src/features/files/data/transfers_service.dart';
import 'package:syncter/src/features/files/domain/entry_status.dart';
import 'package:syncter/src/features/files/domain/file_actions.dart';
import 'package:syncter/src/features/files/domain/folder_path.dart';
import 'package:syncter/src/features/files/domain/location_models.dart';
import 'package:syncter/src/features/files/domain/places.dart';
import 'package:syncter/src/features/files/domain/search_path.dart';
import 'package:syncter/src/features/files/domain/transfer_job.dart';
import 'package:syncter/src/features/files/domain/transfer_labels.dart';
import 'package:syncter/src/features/files/presentation/files_controls.dart';
import 'package:syncter/src/features/files/presentation/folder_entries_view.dart';
import 'package:syncter/src/features/files/presentation/name_search_screens.dart';
import 'package:syncter/src/features/files/presentation/offline_space_screen.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_enums.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_pair.dart';
import 'package:syncter/src/features/folder_sync/presentation/folder_sync_pair_detail_screen.dart';

import 'files_test_support.dart';

class _EmptyStore implements FilesPreferencesStore {
  @override
  Future<String?> read() async => null;

  @override
  Future<void> write(String json) async {}
}

const _gb = 1000 * 1000 * 1000;

final _pair = SyncPair(
  id: 'p1',
  repositoryId: 'repo-1',
  name: 'Docs',
  mode: SyncMode.twoWay,
  createdAt: DateTime.utc(2026, 12, 1),
  updatedAt: DateTime.utc(2026, 12, 1),
);

const _repository = RepositoryConfig(
  id: 'repo-1',
  name: 'Work files',
  path: '/backup/workfiles',
);

final _connection = FolderPath([FolderRef(id: 'conn:abc', title: 'Work S3')]);

final _pairRoot = FolderPath([FolderRef(id: 'pair:p1/a', title: 'Docs')]);

/// Every test engine: folder listings by ID, and a resolve that knows the
/// kind of each ID.
FakeEngine _engine({
  Map<String, List<Map<String, dynamic>>> folders = const {},
  Map<String, FakeHandler> handlers = const {},
}) {
  return FakeEngine({
    'listStart': (payload) {
      final id = jsonDecode(payload)['id'] as String;
      return okEnvelope({'listing_id': 'list:$id'});
    },
    'listNext': (payload) {
      final id = payload.substring('list:'.length);
      return okEnvelope({'items': folders[id] ?? const [], 'done': true});
    },
    'listCancel': (_) => okEnvelope(),
    'resolve': (payload) {
      final id = jsonDecode(payload)['id'] as String;
      final kind = id.startsWith('conn:')
          ? 'conn'
          : id.startsWith('pair:')
          ? 'pair'
          : 'local';
      return okEnvelope(
        locationJson(
          id,
          kind: kind,
          backend: kind,
          capabilities: kind == 'conn' ? plainS3Caps : localCaps,
        ),
      );
    },
    'transfersList': (_) => okEnvelope({'jobs': const []}),
    ...handlers,
  });
}

Map<String, dynamic> _listed(
  String name, {
  String parent = 'conn:abc',
  bool folder = false,
  int size = 0,
  bool pinned = false,
  bool present = false,
  String status = '',
  String error = '',
}) => {
  ...entryJson(name, folder: folder, size: size, parent: parent),
  if (pinned) 'pinned': true,
  if (present) 'present': true,
  if (status.isNotEmpty) 'status': status,
  if (error.isNotEmpty) 'error': error,
};

/// A sync pair whose files the storage refused, one row per [errors] entry.
Map<String, List<Map<String, dynamic>>> _refusedPair(List<String> errors) => {
  'pair:p1/a': [
    for (var i = 0; i < errors.length; i++)
      _listed(
        'file$i.bin',
        parent: 'pair:p1/a',
        size: 1000,
        status: 'error',
        error: errors[i],
      ),
  ],
};

/// Connection root with a pinned folder, a pinned file that is still
/// downloading, and a file that is online only.
final _connectionItems = {
  'conn:abc': [
    _listed('designs', folder: true, pinned: true, present: true),
    _listed('brief.pdf', size: 2100000, pinned: true),
    _listed('demo.mp4', size: 480000000),
  ],
};

final _pairItems = {
  'pair:p1/a': [
    _listed('plan.docx', parent: 'pair:p1/a', size: 48000, status: 'synced'),
    _listed('notes.md', parent: 'pair:p1/a', size: 6000, status: 'syncing'),
    _listed(
      'budget.xlsx',
      parent: 'pair:p1/a',
      size: 84000,
      status: 'conflict',
    ),
    _listed('big.mov', parent: 'pair:p1/a', status: 'pending'),
  ],
};

List<PlaceSection> _places() => groupPlaces({
  PlaceGroup.connections: [
    PlaceItem(
      key: 'conn:abc',
      title: 'Work S3',
      target: FolderTarget(_connection),
    ),
  ],
});

Future<void> _pump(
  WidgetTester tester,
  Widget home, {
  required Size size,
  required FakeEngine engine,
  List<Override> overrides = const [],
  DateTime? lastSynced,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  // A fresh scope each time: Riverpod rejects a changed override count.
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        filesPreferencesStoreProvider.overrideWithValue(_EmptyStore()),
        locationsServiceProvider.overrideWithValue(
          LocationsService(engine.invoke),
        ),
        pinsServiceProvider.overrideWithValue(PinsService(engine.invoke)),
        nameIndexServiceProvider.overrideWithValue(
          NameIndexService(engine.invoke),
        ),
        transfersServiceProvider.overrideWithValue(
          TransfersService(engine.invoke),
        ),
        backupsByTokenProvider.overrideWith((ref) async => const {}),
        syncPairLastSyncedProvider.overrideWith((ref, id) async => lastSynced),
        ...overrides,
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.light,
        ),
        home: home,
      ),
    ),
  );
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Lets async providers and the sheets they open finish.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Widget _folder(FolderPath path, {bool desktop = false}) => Scaffold(
  body: FolderEntriesView(path: path, desktop: desktop, onOpenFolder: (_) {}),
);

void main() {
  group('pure helpers', () {
    test('a file hit opens the folder it sits in, with each folder crumb', () {
      final hit = SearchHit.fromJson({
        'id': 'conn:abc/projects/2026/invoice-march.pdf',
        'name': 'invoice-march.pdf',
        'path': 'projects/2026/invoice-march.pdf',
        'is_folder': false,
        'place': 'conn:abc',
      });
      final path = searchHitPath(hit, placeTitle: 'Work S3');
      expect(path.crumbs.map((c) => c.id), [
        'conn:abc',
        'conn:abc/projects',
        'conn:abc/projects/2026',
      ]);
      expect(path.crumbs.map((c) => c.title), ['Work S3', 'projects', '2026']);
    });

    test('a folder hit opens itself', () {
      final hit = SearchHit.fromJson({
        'id': 'conn:abc/archive',
        'name': 'archive',
        'path': 'archive',
        'is_folder': true,
        'place': 'conn:abc',
      });
      expect(
        searchHitPath(hit, placeTitle: 'Work S3').crumbs.last.id,
        'conn:abc/archive',
      );
    });

    test('a backup hit keeps the snapshot in its root', () {
      final hit = SearchHit.fromJson({
        'id': 'snap:tok/abcd/docs/a.txt',
        'name': 'a.txt',
        'path': 'docs/a.txt',
        'is_folder': false,
        'place': 'snap:tok',
      });
      final path = searchHitPath(hit, placeTitle: 'Work files');
      expect(path.crumbs.map((c) => c.id), [
        'snap:tok/abcd',
        'snap:tok/abcd/docs',
      ]);
    });

    test('keep and pair status labels', () {
      const kept = FileEntry(
        id: 'conn:abc/a',
        name: 'a',
        path: 'a',
        isFolder: false,
        size: 1,
        pinned: true,
        present: true,
      );
      expect(keepStatusLabel(kept), 'Kept on device');
      expect(
        keepStatusLabel(
          const FileEntry(
            id: 'x',
            name: 'x',
            path: 'x',
            isFolder: false,
            size: 1,
            pinned: true,
          ),
        ),
        'Kept · downloading',
      );
      expect(
        keepStatusLabel(
          const FileEntry(
            id: 'x',
            name: 'x',
            path: 'x',
            isFolder: false,
            size: 1,
          ),
        ),
        'Online only',
      );
      expect(
        keepStatusLabel(
          const FileEntry(
            id: 'x',
            name: 'x',
            path: 'x',
            isFolder: true,
            size: 0,
          ),
        ),
        isNull,
      );
      expect(pairStatusLabel('conflict'), 'Conflict · Review');
      expect(pairStatusLabel('synced'), 'Synced');
      expect(isPairRootId('pair:p1/a'), isTrue);
      expect(isPairRootId('pair:p1/a/notes.md'), isFalse);
    });

    test('a pin bigger than the whole limit waits for the setting', () {
      final pins = KeptPins(
        limitBytes: 20 * _gb,
        pins: const [
          KeptPin(
            id: 'pin-1',
            location: 'conn:abc/big.iso',
            isFolder: false,
            state: 'pending',
            bytes: 30 * _gb,
          ),
        ],
      );
      expect(pins.isBiggerThanLimit(pins.pins.single), isTrue);
      expect(const KeptPins().isBiggerThanLimit(pins.pins.single), isFalse);
    });

    test('sync and keep jobs have their own titles', () {
      final sync = TransferJob.fromJson(
        jobJson('j1', kind: 'sync', source: 'pair:p1/a', dest: 'pair:p1/b'),
      );
      expect(transferTitle(sync), 'Sync pair');
    });

    test('a connection file offers Keep on this device', () {
      const location = FileLocation(
        id: 'conn:abc',
        kind: 'conn',
        backend: 's3',
        capabilities: LocationCapabilities(read: true, delete: true),
      );
      expect(
        entryActions(location, isFolder: false),
        contains(FileAction.keepOnDevice),
      );
      expect(actionLabel(FileAction.keepOnDevice), 'Keep on this device');
      expect(
        actionLabel(FileAction.keepOnDevice, kept: true),
        'Stop keeping on this device',
      );
    });
  });

  group('engine calls', () {
    test('sync, pin and index calls send the contract shapes', () async {
      final engine = _engine(
        handlers: {
          'transfersAddSync': (_) =>
              okEnvelope({'job': jobJson('j1', kind: 'sync')}),
          'pin': (_) => okEnvelope(),
          'indexRebuild': (_) => okEnvelope({'indexed': 3}),
          'setPinLimit': (_) => okEnvelope(),
        },
      );
      final transfers = TransfersService(engine.invoke);
      await transfers.addSync(pair: 'p1', dryRun: true);
      expect(
        engine.callsTo('transfersAddSync').single.payload,
        '{"pair":"p1","dry_run":true}',
      );

      final index = NameIndexService(engine.invoke);
      expect(await index.rebuild('conn:abc', requestId: 'r1'), 3);
      expect(
        engine.callsTo('indexRebuild').single.payload,
        '{"id":"conn:abc","request_id":"r1"}',
      );

      await PinsService(engine.invoke).setLimit(20 * _gb);
      expect(
        engine.callsTo('setPinLimit').single.payload,
        '{"limit_bytes":${20 * _gb}}',
      );
    });
  });

  group('sync pairs in Files', () {
    testWidgets(
      'a pair lists each file with its status and the header actions',
      (tester) async {
        final engine = _engine(folders: _pairItems);
        await _pump(
          tester,
          _folder(_pairRoot),
          size: const Size(390, 844),
          engine: engine,
          overrides: [
            syncPairPlaceProvider.overrideWith((ref, id) async => _pair),
          ],
        );

        expect(find.text('Two-way'), findsOneWidget);
        expect(find.text('SYNC NOW'), findsOneWidget);
        expect(find.text('DRY RUN'), findsOneWidget);
        expect(find.text('Synced'), findsOneWidget);
        expect(find.text('Syncing'), findsOneWidget);
        expect(find.text('Conflict · Review'), findsOneWidget);
        expect(find.text('Waiting to sync'), findsOneWidget);
      },
    );

    testWidgets('the desktop STATUS column draws an icon per status (1280)', (
      tester,
    ) async {
      final engine = _engine(
        folders: {
          'pair:p1/a': [
            _listed('plan.docx', parent: 'pair:p1/a', status: 'synced'),
            _listed('notes.md', parent: 'pair:p1/a', status: 'syncing'),
            _listed('budget.xlsx', parent: 'pair:p1/a', status: 'conflict'),
            _listed(
              'big.mov',
              parent: 'pair:p1/a',
              status: 'error',
              error: 'too_large',
            ),
          ],
        },
      );
      await _pump(
        tester,
        _folder(_pairRoot, desktop: true),
        size: const Size(1280, 900),
        engine: engine,
        overrides: [
          syncPairPlaceProvider.overrideWith((ref, id) async => _pair),
        ],
      );

      for (final name in const ['check', 'refresh-cw', 'triangle-alert', 'x']) {
        expect(
          find.byWidgetPredicate((w) => w is QuietGlyph && w.name == name),
          findsOneWidget,
        );
      }
      final light = Brightness.light;
      Color colorOf(String text) =>
          tester.widget<Text>(find.text(text)).style!.color!;
      expect(colorOf('Synced'), ToneRole.green.accent(light));
      expect(colorOf('Syncing'), ToneRole.violet.accent(light));
      expect(colorOf('Conflict · Review'), ToneRole.amber.accent(light));
      expect(colorOf('Too large'), ToneRole.rose.accent(light));
      expect(tester.takeException(), isNull);
    });

    testWidgets('a refused file names its reason on the desktop row (1280)', (
      tester,
    ) async {
      final engine = _engine(
        folders: _refusedPair(['too_large', 'quota_exceeded', 'other']),
      );
      await _pump(
        tester,
        _folder(_pairRoot, desktop: true),
        size: const Size(1280, 900),
        engine: engine,
        overrides: [
          syncPairPlaceProvider.overrideWith((ref, id) async => _pair),
        ],
      );

      expect(find.text('Too large'), findsOneWidget);
      expect(find.text('Storage is full'), findsOneWidget);
      // The status of quota_exceeded and other, and other's details line.
      expect(find.text('Storage refused this file'), findsNWidgets(3));
      expect(tester.takeException(), isNull);
    });

    testWidgets('a refused file names its reason on the phone row (390)', (
      tester,
    ) async {
      final engine = _engine(
        folders: _refusedPair([
          'too_large',
          'quota_exceeded',
          'name_invalid',
          'permission_denied',
        ]),
      );
      await _pump(
        tester,
        _folder(_pairRoot),
        size: const Size(390, 844),
        engine: engine,
        overrides: [
          syncPairPlaceProvider.overrideWith((ref, id) async => _pair),
        ],
      );

      expect(find.text('Too large'), findsOneWidget);
      expect(
        find.text('Storage refused this file · Storage is full'),
        findsOneWidget,
      );
      expect(
        find.text(
          'Storage refused this file · Name not allowed by this storage',
        ),
        findsOneWidget,
      );
      expect(
        find.text('Storage refused this file · No permission at this storage'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('the pair header says when it last synced (390)', (
      tester,
    ) async {
      final engine = _engine(folders: _pairItems);
      await _pump(
        tester,
        _folder(_pairRoot),
        size: const Size(390, 844),
        engine: engine,
        lastSynced: DateTime.now().subtract(const Duration(minutes: 2)),
        overrides: [
          syncPairPlaceProvider.overrideWith((ref, id) async => _pair),
        ],
      );

      await _settle(tester);
      expect(find.text('Two-way · Last synced 2 min ago'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Sync now and Dry run queue sync jobs for the pair', (
      tester,
    ) async {
      final engine = _engine(
        folders: _pairItems,
        handlers: {
          'transfersAddSync': (_) =>
              okEnvelope({'job': jobJson('j1', kind: 'sync')}),
        },
      );
      await _pump(
        tester,
        _folder(_pairRoot),
        size: const Size(390, 844),
        engine: engine,
        overrides: [
          syncPairPlaceProvider.overrideWith((ref, id) async => _pair),
        ],
      );

      await tester.tap(find.text('SYNC NOW'));
      await _settle(tester);
      await tester.tap(find.text('DRY RUN'));
      await _settle(tester);

      final calls = engine.callsTo('transfersAddSync');
      expect(calls.map((call) => call.payload), [
        '{"pair":"p1","dry_run":false}',
        '{"pair":"p1","dry_run":true}',
      ]);
    });

    testWidgets('a running sync shows only Cancel, which cancels its job', (
      tester,
    ) async {
      final engine = _engine(
        folders: _pairItems,
        handlers: {
          'transfersList': (_) => okEnvelope({
            'jobs': [
              jobJson(
                'j1',
                kind: 'sync',
                state: 'running',
                source: 'pair:p1/a',
                dest: 'pair:p1/b',
              ),
            ],
          }),
        },
      );
      await _pump(
        tester,
        _folder(_pairRoot),
        size: const Size(390, 844),
        engine: engine,
        overrides: [
          syncPairPlaceProvider.overrideWith((ref, id) async => _pair),
        ],
      );

      expect(find.textContaining('Syncing now'), findsOneWidget);
      expect(find.text('SYNC NOW'), findsNothing);
      await tester.tap(find.text('CANCEL'));
      await _settle(tester);
      expect(engine.callsTo('transfersCancel').single.payload, 'j1');
    });

    testWidgets('a conflict row opens the pair\'s conflict screen', (
      tester,
    ) async {
      final engine = _engine(folders: _pairItems);
      await _pump(
        tester,
        _folder(_pairRoot),
        size: const Size(390, 844),
        engine: engine,
        overrides: [
          syncPairPlaceProvider.overrideWith((ref, id) async => _pair),
          repositoriesProvider.overrideWith((ref) async => [_repository]),
        ],
      );

      await tester.tap(find.text('budget.xlsx'));
      await _settle(tester);
      expect(find.byType(FolderSyncPairDetailScreen), findsOneWidget);
    });
  });

  group('keep on this device', () {
    testWidgets('pinned and present are two states in a listing', (
      tester,
    ) async {
      final engine = _engine(folders: _connectionItems);
      await _pump(
        tester,
        _folder(_connection),
        size: const Size(390, 844),
        engine: engine,
      );

      expect(find.text('Folder · Kept on device'), findsOneWidget);
      expect(find.text('2.1 MB · Kept · downloading'), findsOneWidget);
      expect(find.text('demo.mp4'), findsOneWidget);
    });

    testWidgets('the desktop STATUS column names the keep state', (
      tester,
    ) async {
      final engine = _engine(folders: _connectionItems);
      await _pump(
        tester,
        _folder(_connection, desktop: true),
        size: const Size(1280, 900),
        engine: engine,
      );

      expect(find.text('Kept on device'), findsOneWidget);
      expect(find.text('Kept · downloading'), findsOneWidget);
      expect(find.text('Online only'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the desktop Keep panel shows the download progress (1280)', (
      tester,
    ) async {
      final engine = _engine(
        folders: _connectionItems,
        handlers: {
          'pins': (_) => okEnvelope({
            'pins': [
              {
                'id': 'pin-1',
                'location': 'conn:abc/brief.pdf',
                'kind': 'file',
                'state': 'running',
                'bytes': 1050000,
              },
            ],
          }),
        },
      );
      await _pump(
        tester,
        _folder(_connection, desktop: true),
        size: const Size(1280, 900),
        engine: engine,
      );

      // brief.pdf is kept and still downloading; its row holds the More menu.
      final row = find.ancestor(
        of: find.text('brief.pdf'),
        matching: find.byType(Row),
      );
      await tester.tap(
        find.descendant(of: row.first, matching: find.byTooltip('More')),
      );
      await _settle(tester);
      await tester.tap(find.text('Stop keeping on this device'));
      await _settle(tester);

      expect(find.byType(ToneProgressBar), findsOneWidget);
      final bar = tester.widget<ToneProgressBar>(find.byType(ToneProgressBar));
      expect(bar.value, closeTo(0.5, 0.001));
      expect(bar.indeterminate, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Keep on this device pins the item', (tester) async {
      final engine = _engine(
        folders: _connectionItems,
        handlers: {
          'pin': (_) => okEnvelope({
            'pin': {
              'id': 'pin-2',
              'location': 'conn:abc/demo.mp4',
              'kind': 'file',
              'state': 'pending',
              'bytes': 480000000,
            },
          }),
        },
      );
      await _pump(
        tester,
        _folder(_connection),
        size: const Size(390, 844),
        engine: engine,
      );

      await tester.longPress(find.text('demo.mp4'));
      await _settle(tester);
      await tester.tap(find.byTooltip('More'));
      await _settle(tester);
      await tester.tap(find.text('Keep on this device'));
      await _settle(tester);

      expect(
        engine.callsTo('pin').single.payload,
        '{"id":"conn:abc/demo.mp4"}',
      );
    });

    testWidgets('Stop keeping on this device unpins the kept copy', (
      tester,
    ) async {
      final engine = _engine(
        folders: _connectionItems,
        handlers: {
          'pins': (_) => okEnvelope({
            'pins': [
              {
                'id': 'pin-1',
                'location': 'conn:abc/brief.pdf',
                'kind': 'file',
                'state': 'pinned',
                'bytes': 2100000,
              },
            ],
            'used_bytes': 2100000,
            'limit_bytes': 0,
            'free_bytes': 90000000000,
            'low_space': false,
          }),
        },
      );
      await _pump(
        tester,
        _folder(_connection),
        size: const Size(390, 844),
        engine: engine,
      );

      await tester.longPress(find.text('brief.pdf'));
      await _settle(tester);
      await tester.tap(find.byTooltip('More'));
      await _settle(tester);
      await tester.tap(find.text('Stop keeping on this device'));
      await _settle(tester);

      expect(engine.callsTo('unpin').single.payload, '{"id":"pin-1"}');
    });
  });

  group('search', () {
    testWidgets(
      'typing filters the open folder and offers search of all places',
      (tester) async {
        final engine = _engine(folders: _connectionItems);
        await _pump(
          tester,
          _folder(_connection),
          size: const Size(390, 844),
          engine: engine,
        );

        expect(find.text('Search all indexed places'), findsNothing);
        await tester.enterText(find.byKey(filesFilterFieldKey), 'bri');
        await _settle(tester);
        expect(find.text('brief.pdf'), findsOneWidget);
        expect(find.text('demo.mp4'), findsNothing);
        expect(find.text('Search all indexed places'), findsOneWidget);
      },
    );

    testWidgets('a result opens its folder in Files', (tester) async {
      final engine = _engine(
        handlers: {
          'search': (_) => okEnvelope({
            'results': [
              {
                'id': 'conn:abc/projects/2026/invoice-march.pdf',
                'name': 'invoice-march.pdf',
                'path': 'projects/2026/invoice-march.pdf',
                'is_folder': false,
                'place': 'conn:abc',
              },
            ],
          }),
        },
      );
      FolderPath? opened;
      await _pump(
        tester,
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => NameSearchScreen(
                      initialQuery: 'invoice',
                      onOpenFolder: (path) => opened = path,
                    ),
                  ),
                ),
                child: const Text('go'),
              ),
            ),
          ),
        ),
        size: const Size(390, 844),
        engine: engine,
        overrides: [
          placeSectionsProvider.overrideWith((ref) async => _places()),
        ],
      );
      await tester.tap(find.text('go'));
      await _settle(tester);

      expect(find.text('invoice-march.pdf'), findsOneWidget);
      expect(find.text('projects › 2026'), findsOneWidget);
      expect(find.text('Work S3'), findsWidgets);
      await tester.tap(find.text('invoice-march.pdf'));
      await _settle(tester);

      expect(opened?.crumbs.last.id, 'conn:abc/projects/2026');
      expect(
        engine.callsTo('search').single.payload,
        '{"query":"invoice","limit":100}',
      );
    });

    testWidgets('an off index and an empty result read in the app style', (
      tester,
    ) async {
      final off = _engine(
        handlers: {'search': (_) => failEnvelope('INDEX_OFF')},
      );
      await _pump(
        tester,
        const NameSearchScreen(initialQuery: 'brief', onOpenFolder: _noOpen),
        size: const Size(390, 844),
        engine: off,
        overrides: [
          placeSectionsProvider.overrideWith((ref) async => _places()),
        ],
      );
      expect(find.text('The search index is off'), findsOneWidget);
      expect(find.text('SEARCH INDEX'), findsOneWidget);

      final empty = _engine(
        handlers: {
          'search': (_) => okEnvelope({'results': const []}),
        },
      );
      await _pump(
        tester,
        const NameSearchScreen(initialQuery: 'zzz', onOpenFolder: _noOpen),
        size: const Size(390, 844),
        engine: empty,
        overrides: [
          placeSectionsProvider.overrideWith((ref) async => _places()),
        ],
      );
      expect(find.text('Nothing matches “zzz”'), findsOneWidget);
    });

    testWidgets('index toggles per place, and a rebuild reports its count', (
      tester,
    ) async {
      final engine = _engine(
        handlers: {
          'indexPlaces': (_) => okEnvelope({
            'places': [
              {'place': 'conn:abc', 'indexed': true},
            ],
          }),
          'indexRebuild': (_) => okEnvelope({'indexed': 12}),
        },
      );
      await _pump(
        tester,
        const SearchIndexScreen(),
        size: const Size(390, 844),
        engine: engine,
        overrides: [
          placeSectionsProvider.overrideWith((ref) async => _places()),
          repositoriesProvider.overrideWith((ref) async => const []),
        ],
      );

      expect(find.text('Indexed'), findsOneWidget);
      await tester.tap(find.text('Work S3'));
      await _settle(tester);
      expect(engine.callsTo('indexOff').single.payload, '{"id":"conn:abc"}');

      await tester.tap(find.text('REBUILD INDEX'));
      await _settle(tester);
      expect(engine.callsTo('indexRebuild'), hasLength(1));
      expect(find.text('Indexed 12 names.'), findsOneWidget);
    });
  });

  group('search index switches', () {
    List<Map<String, dynamic>> on(List<String> places) => [
      for (final place in places) {'place': place, 'indexed': true},
    ];

    Future<void> pumpIndex(WidgetTester tester, FakeEngine engine) => _pump(
      tester,
      const SearchIndexScreen(),
      size: const Size(390, 844),
      engine: engine,
      overrides: [
        placeSectionsProvider.overrideWith((ref) async => _places()),
        repositoriesProvider.overrideWith((ref) async => const []),
      ],
    );

    testWidgets(
      'turning a place on shows the read, and a second tap stops it',
      (tester) async {
        var answer = Completer<Map<String, dynamic>>();
        final engine = _engine(
          handlers: {
            'indexPlaces': (_) => okEnvelope({'places': on(const [])}),
            'indexOn': (_) => answer.future,
            'indexCancel': (_) {
              answer.complete(failEnvelope('CANCELLED'));
              return okEnvelope({'cancelled': 1});
            },
          },
        );
        await pumpIndex(tester, engine);
        expect(find.text('Not indexed'), findsOneWidget);

        await tester.tap(find.text('Work S3'));
        await _settle(tester);
        expect(find.text('Reading names… Tap to stop.'), findsOneWidget);

        await tester.tap(find.text('Work S3'));
        await _settle(tester);
        expect(engine.callsTo('indexOn'), hasLength(1));
        final request =
            jsonDecode(engine.callsTo('indexOn').single.payload) as Map;
        expect(request['id'], 'conn:abc');
        expect(
          engine.callsTo('indexCancel').single.payload,
          request['request_id'],
        );
        expect(find.text('Not indexed'), findsOneWidget);
        expect(find.byType(SnackBar), findsNothing);

        // A read that fails says why and leaves the switch off.
        answer = Completer()..complete(failEnvelope('LIST_ERROR'));
        await tester.tap(find.text('Work S3'));
        await _settle(tester);
        expect(
          find.textContaining("Couldn't read this folder"),
          findsOneWidget,
        );
        expect(find.text('Not indexed'), findsOneWidget);
        await tester.pump(const Duration(seconds: 7));
      },
    );

    testWidgets('the read goes on when the page closes, and shows again', (
      tester,
    ) async {
      final answer = Completer<Map<String, dynamic>>();
      var indexed = const <String>[];
      final engine = _engine(
        handlers: {
          'indexPlaces': (_) => okEnvelope({'places': on(indexed)}),
          'indexOn': (_) => answer.future,
        },
      );
      await _pump(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const SearchIndexScreen(),
              ),
            ),
            child: const Text('go'),
          ),
        ),
        size: const Size(390, 844),
        engine: engine,
        overrides: [
          placeSectionsProvider.overrideWith((ref) async => _places()),
          repositoriesProvider.overrideWith((ref) async => const []),
        ],
      );
      await tester.tap(find.text('go'));
      await _settle(tester);
      await tester.tap(find.text('Work S3'));
      await _settle(tester);
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await _settle(tester);
      await tester.tap(find.text('go'));
      await _settle(tester);
      expect(find.text('Reading names… Tap to stop.'), findsOneWidget);

      indexed = const ['conn:abc'];
      answer.complete(okEnvelope({'place': 'conn:abc', 'indexed': true}));
      await _settle(tester);
      expect(find.text('Indexed'), findsOneWidget);
      expect(engine.callsTo('indexOn'), hasLength(1));
    });

    testWidgets('a place that is gone can be turned off and stops no rebuild', (
      tester,
    ) async {
      var indexed = const ['conn:abc', 'conn:gone'];
      final engine = _engine(
        handlers: {
          'indexPlaces': (_) => okEnvelope({'places': on(indexed)}),
          'indexRebuild': (_) => okEnvelope({'indexed': 5}),
          'indexOff': (_) {
            indexed = const ['conn:abc'];
            return okEnvelope();
          },
        },
      );
      await pumpIndex(tester, engine);

      await tester.tap(find.text('REBUILD INDEX'));
      await _settle(tester);
      expect(engine.callsTo('indexRebuild'), hasLength(1));
      expect(find.text('Indexed 5 names.'), findsOneWidget);

      await tester.tap(find.text('Not set up any more'));
      await _settle(tester);
      expect(engine.callsTo('indexOff').single.payload, '{"id":"conn:gone"}');
      expect(find.text('Not set up any more'), findsNothing);
    });

    testWidgets('typing searches once the person pauses', (tester) async {
      final engine = _engine(
        handlers: {
          'search': (_) => okEnvelope({'results': const []}),
        },
      );
      await _pump(
        tester,
        const NameSearchScreen(initialQuery: '', onOpenFolder: _noOpen),
        size: const Size(390, 844),
        engine: engine,
        overrides: [
          placeSectionsProvider.overrideWith((ref) async => _places()),
        ],
      );
      for (final text in ['i', 'in', 'inv', 'invo']) {
        await tester.enterText(find.byType(EditableText), text);
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(engine.callsTo('search'), isEmpty);
      await tester.pump(const Duration(milliseconds: 300));
      await _settle(tester);
      expect(
        engine.callsTo('search').single.payload,
        '{"query":"invo","limit":100}',
      );

      // An emptied field drops the results at once.
      await tester.enterText(find.byType(EditableText), '');
      await tester.pump();
      expect(find.text('Nothing matches “invo”'), findsNothing);
    });

    testWidgets('a late answer to an earlier search is not shown', (
      tester,
    ) async {
      final first = Completer<Map<String, dynamic>>();
      final engine = _engine(
        handlers: {
          'search': (payload) => jsonDecode(payload)['query'] == 'inv'
              ? first.future
              : okEnvelope({'results': const []}),
        },
      );
      await _pump(
        tester,
        const NameSearchScreen(initialQuery: 'inv', onOpenFolder: _noOpen),
        size: const Size(390, 844),
        engine: engine,
        overrides: [
          placeSectionsProvider.overrideWith((ref) async => _places()),
        ],
      );
      await tester.enterText(find.byType(EditableText), 'invoice');
      await tester.pump(const Duration(milliseconds: 300));
      await _settle(tester);
      expect(find.text('Nothing matches “invoice”'), findsOneWidget);

      first.complete(
        okEnvelope({
          'results': [
            {
              'id': 'conn:abc/inventory.txt',
              'name': 'inventory.txt',
              'path': 'inventory.txt',
              'is_folder': false,
              'place': 'conn:abc',
            },
          ],
        }),
      );
      await _settle(tester);
      expect(find.text('inventory.txt'), findsNothing);
      expect(find.text('Nothing matches “invoice”'), findsOneWidget);
    });
  });

  group('keep limit and space', () {
    testWidgets('under 5 GB free shows the warning and a limit row', (
      tester,
    ) async {
      final engine = _engine(
        handlers: {
          'pins': (_) => okEnvelope({
            'pins': const [],
            'used_bytes': 4200000000,
            'limit_bytes': 0,
            'free_bytes': 3000000000,
            'low_space': true,
          }),
        },
      );
      await _pump(
        tester,
        const OfflineSpaceScreen(),
        size: const Size(390, 844),
        engine: engine,
      );

      expect(find.text('Less than 5 GB free on this device.'), findsOneWidget);
      expect(find.text('SET LIMIT'), findsOneWidget);
      expect(find.text('No limit'), findsOneWidget);
    });

    testWidgets('the limit setting saves in bytes', (tester) async {
      final engine = _engine(
        handlers: {
          'pins': (_) => okEnvelope({
            'pins': const [],
            'used_bytes': 0,
            'limit_bytes': 0,
            'free_bytes': 90000000000,
            'low_space': false,
          }),
        },
      );
      await _pump(
        tester,
        const OfflineSpaceScreen(),
        size: const Size(390, 844),
        engine: engine,
      );

      await tester.tap(find.text('No limit').first);
      await _settle(tester);
      await tester.enterText(find.byType(TextField).last, '20');
      await tester.tap(find.text('SAVE LIMIT'));
      await _settle(tester);

      expect(
        engine.callsTo('setPinLimit').single.payload,
        '{"limit_bytes":${20 * _gb}}',
      );
    });

    testWidgets('a pin bigger than the whole limit says why', (tester) async {
      final engine = _engine(
        handlers: {
          'pins': (_) => okEnvelope({
            'pins': [
              {
                'id': 'pin-9',
                'location': 'conn:abc/big.iso',
                'kind': 'file',
                'state': 'pending',
                'bytes': 30 * _gb,
              },
            ],
            'used_bytes': 0,
            'limit_bytes': 20 * _gb,
            'free_bytes': 90000000000,
            'low_space': false,
          }),
        },
      );
      await _pump(
        tester,
        const OfflineSpaceScreen(),
        size: const Size(390, 844),
        engine: engine,
      );

      expect(
        find.text('Bigger than the space for pinned files'),
        findsOneWidget,
      );
    });

    testWidgets('waiting and failed keeps show, and a failed one is retried', (
      tester,
    ) async {
      final engine = _engine(
        handlers: {
          'pins': (_) => okEnvelope({
            'pins': [
              {
                'id': 'pin-1',
                'location': 'conn:abc/My%20plan.pdf',
                'kind': 'file',
                'state': 'failed',
                'bytes': 10,
              },
              {
                'id': 'pin-2',
                'location': 'conn:abc/later.pdf',
                'kind': 'file',
                'state': 'pending',
                'bytes': 10,
              },
            ],
            'used_bytes': 0,
            'limit_bytes': 0,
            'free_bytes': 90000000000,
          }),
          'pin': (_) => okEnvelope({
            'pin': {
              'id': 'pin-1',
              'location': 'conn:abc/My%20plan.pdf',
              'kind': 'file',
              'state': 'pending',
            },
          }),
        },
      );
      await _pump(
        tester,
        const OfflineSpaceScreen(),
        size: const Size(320, 700),
        engine: engine,
      );

      expect(find.text('Waiting to download'), findsOneWidget);
      expect(find.text('later.pdf'), findsOneWidget);
      await tester.tap(find.text('My plan.pdf'));
      await _settle(tester);

      expect(
        engine.callsTo('pin').single.payload,
        '{"id":"conn:abc/My%20plan.pdf"}',
      );
      expect(find.text("Couldn't finish that. Try again."), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('web fallback and layout', () {
    testWidgets(
      'a place the web cannot browse shows the desktop or mobile text',
      (tester) async {
        final engine = _engine();
        await _pump(
          tester,
          _folder(
            FolderPath([
              FolderRef(id: 'unavailable:conn:abc', title: 'Work S3'),
            ]),
          ),
          size: const Size(1280, 900),
          engine: engine,
        );

        expect(find.text('Open in the desktop or mobile app'), findsOneWidget);
        expect(
          find.text(
            'Browsing Work S3 needs the Syncter desktop or mobile app.',
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets('pair, offline space and search index fit 360 and 1280 wide', (
      tester,
    ) async {
      for (final size in const [Size(360, 800), Size(1280, 900)]) {
        final engine = _engine(folders: _pairItems);
        await _pump(
          tester,
          _folder(_pairRoot, desktop: size.width > 1000),
          size: size,
          engine: engine,
          overrides: [
            syncPairPlaceProvider.overrideWith((ref, id) async => _pair),
          ],
        );
        expect(tester.takeException(), isNull, reason: 'pair at $size');

        await _pump(
          tester,
          const OfflineSpaceScreen(),
          size: size,
          engine: _engine(),
        );
        expect(
          tester.takeException(),
          isNull,
          reason: 'offline space at $size',
        );

        await _pump(
          tester,
          const SearchIndexScreen(),
          size: size,
          engine: _engine(),
          overrides: [
            placeSectionsProvider.overrideWith((ref) async => const []),
            repositoriesProvider.overrideWith((ref) async => const []),
          ],
        );
        expect(tester.takeException(), isNull, reason: 'search index at $size');
      }
    });
  });
}

void _noOpen(FolderPath path) {}
