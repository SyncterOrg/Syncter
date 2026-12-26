import 'dart:async';
import 'dart:convert';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/features/files/application/files_place_roots.dart';
import 'package:syncter/src/features/files/application/files_providers.dart';
import 'package:syncter/src/features/files/application/place_sections.dart';
import 'package:syncter/src/features/files/application/thumbnail_queue.dart';
import 'package:syncter/src/features/files/data/files_preferences_store.dart';
import 'package:syncter/src/features/files/data/file_actions_service.dart';
import 'package:syncter/src/features/files/data/locations_service.dart';
import 'package:syncter/src/features/files/data/transfers_service.dart';
import 'package:syncter/src/features/files/domain/dragged_entry.dart';
import 'package:syncter/src/features/files/domain/file_selection.dart';
import 'package:syncter/src/features/files/domain/file_view.dart';
import 'package:syncter/src/features/files/domain/folder_path.dart';
import 'package:syncter/src/features/files/domain/location_models.dart';
import 'package:syncter/src/features/files/domain/places.dart';
import 'package:syncter/src/features/files/domain/transfer_job.dart';
import 'package:syncter/src/features/files/domain/typed_path.dart';
import 'package:syncter/src/features/files/presentation/desktop_files_view.dart';
import 'package:syncter/src/features/files/presentation/files_drag.dart';
import 'package:syncter/src/features/files/presentation/files_layouts.dart';
import 'package:syncter/src/features/files/presentation/phone_files_view.dart';
import 'package:syncter/src/features/files/presentation/transfers_view.dart';
import 'package:syncter/src/features/permissions/data/storage_access_service.dart';

import '../../support/fake_storage_access.dart';
import 'files_test_support.dart';

/// The connection copy cap for Open (200 MB).
const _openLimit = 200 * 1024 * 1024;

class _EmptyStore implements FilesPreferencesStore {
  @override
  Future<String?> read() async => null;

  @override
  Future<void> write(String json) async {}
}

final _home = FolderPath([FolderRef(id: 'local:home', title: 'Home')]);
final _s3 = FolderPath([FolderRef(id: 'conn:s3', title: 'Work S3')]);
final _ro = FolderPath([FolderRef(id: 'other:ro/', title: 'Read only')]);

List<PlaceSection> _places() => groupPlaces({
  PlaceGroup.thisDevice: [
    PlaceItem(key: 'local:home', title: 'Home', target: FolderTarget(_home)),
  ],
  PlaceGroup.connections: [
    PlaceItem(key: 'conn:s3', title: 'Work S3', target: FolderTarget(_s3)),
    PlaceItem(key: 'other:ro/', title: 'Read only', target: FolderTarget(_ro)),
  ],
});

/// Answers for the places, folders and files these tests open. A fresh map
/// per test so handlers are never shared.
FakeEngine _engine({
  List<Map<String, dynamic>> homeItems = const [],
  Map<String, FakeHandler> more = const {},
}) => FakeEngine({
  'list': (_) => okEnvelope({
    'locations': [locationJson('local:home', capabilities: localCaps)],
  }),
  'resolve': (payload) {
    final id = jsonDecode(payload)['id'] as String;
    return switch (id) {
      'local:home' => okEnvelope(
        locationJson('local:home', capabilities: localCaps),
      ),
      'conn:s3' => okEnvelope(
        locationJson(
          'conn:s3',
          kind: 'conn',
          backend: 's3',
          capabilities: plainS3Caps,
        ),
      ),
      'other:ro/' => okEnvelope(
        locationJson(
          'other:ro/',
          kind: 'conn',
          backend: 'other',
          capabilities: readOnlyCaps,
        ),
      ),
      _ => okEnvelope(
        locationJson(
          id,
          kind: id.startsWith('conn:') ? 'conn' : 'local',
          backend: id.startsWith('conn:') ? 's3' : 'local',
          capabilities: id.startsWith('conn:') ? plainS3Caps : localCaps,
        ),
      ),
    };
  },
  'listStart': (payload) {
    final id = jsonDecode(payload)['id'] as String;
    return okEnvelope({
      'listing_id': 'l${id.hashCode.toRadixString(16).padLeft(16, '0')}',
      'listed_at': '2026-12-20T00:00:00Z',
      'cached': false,
    });
  },
  'listNext': (_) => okEnvelope({'items': homeItems, 'done': true}),
  ...more,
});

/// Pumps [home] with fakes. [invoke] answers engine calls (default: [engine]),
/// so a test can hold a call open.
Future<void> _pump(
  WidgetTester tester,
  Widget home, {
  required FakeEngine engine,
  required Size size,
  Future<Map<String, dynamic>> Function(String method, String payload)? invoke,
  List<PlaceSection> places = const [],
  List<Override> overrides = const [],
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final call = invoke ?? engine.invoke;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        filesPreferencesStoreProvider.overrideWithValue(_EmptyStore()),
        placeSectionsProvider.overrideWith((ref) async => places),
        locationsServiceProvider.overrideWithValue(LocationsService(call)),
        fileActionsServiceProvider.overrideWithValue(FileActionsService(call)),
        transfersServiceProvider.overrideWithValue(TransfersService(call)),
        storageAccessServiceProvider.overrideWithValue(
          FakeStorageAccess(allowed: true),
        ),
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
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester, {int frames = 12}) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// A phone folder page for [path] with the listed [items].
Future<void> _pumpPhoneFolder(
  WidgetTester tester, {
  required FolderPath path,
  required FakeEngine engine,
  Future<Map<String, dynamic>> Function(String method, String payload)? invoke,
  List<Override> overrides = const [],
}) => _pump(
  tester,
  PhoneFolderScreen(path: path),
  engine: engine,
  size: const Size(390, 844),
  invoke: invoke,
  overrides: overrides,
);

/// Opens a file's menu on a phone (tap) and taps [label].
Future<void> _menuTap(WidgetTester tester, String name, String label) async {
  await tester.tap(find.text(name));
  await _settle(tester);
  await tester.tap(find.text(label));
  await _settle(tester);
}

Map<String, dynamic> _copyOk(String path, {bool cached = false}) =>
    okEnvelope({'path': path, 'size': 6000, 'cached': cached});

/// Records the paths the system opener was asked to open.
class _Opener {
  final List<String> opened = [];

  void install(WidgetTester tester) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('open_file'), (
          call,
        ) async {
          final args = Map<String, dynamic>.from(call.arguments as Map);
          opened.add(args['file_path'] as String);
          return jsonEncode({'type': 0, 'message': 'done'});
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('open_file'), null);
    });
  }
}

/// Holds `localCopy` calls open until `localCopyCancel` (or a test) ends them.
class _HoldingCopies {
  _HoldingCopies(this.engine);

  final FakeEngine engine;
  final Map<String, Completer<Map<String, dynamic>>> _pending = {};

  Future<Map<String, dynamic>> invoke(String method, String payload) {
    if (method == 'localCopy') {
      final id = jsonDecode(payload)['request_id'] as String;
      final completer = Completer<Map<String, dynamic>>();
      _pending[id] = completer;
      engine.calls.add(FakeCall(method, payload));
      return completer.future;
    }
    if (method == 'localCopyCancel') {
      engine.calls.add(FakeCall(method, payload));
      final completer = _pending.remove(payload);
      completer?.complete(failEnvelope('CANCELLED'));
      return Future.value(okEnvelope());
    }
    return engine.invoke(method, payload);
  }
}

Map<String, dynamic> _jobWith(
  String id, {
  String kind = 'upload',
  String state = 'done',
  int skippedLinks = 0,
  int skippedOwnFolders = 0,
}) => {
  ...jobJson(id, kind: kind, state: state),
  if (skippedLinks > 0) 'skipped_links': skippedLinks,
  if (skippedOwnFolders > 0) 'skipped_own_folders': skippedOwnFolders,
};

void main() {
  group('service payloads and parsing', () {
    test('a local copy sends the cap and the request ID', () async {
      final engine = FakeEngine({'localCopy': (_) => _copyOk('/d/a.pdf')});
      final copy = await LocationsService(
        engine.invoke,
      ).localCopy(id: 'conn:s3/a.pdf', requestId: 'r1', maxBytes: _openLimit);

      expect(copy.path, '/d/a.pdf');
      expect(jsonDecode(engine.callsTo('localCopy').single.payload), {
        'id': 'conn:s3/a.pdf',
        'max_bytes': _openLimit,
        'request_id': 'r1',
      });
    });

    test('cancelling a copy sends the bare request ID', () async {
      final engine = FakeEngine();
      await LocationsService(engine.invoke).cancelLocalCopy('r1');

      expect(engine.callsTo('localCopyCancel').single.payload, 'r1');
    });

    test('upload sends the paths and returns one job each', () async {
      final engine = FakeEngine({
        'transfersAddUpload': (_) => okEnvelope({
          'jobs': [
            jobJson('j1', kind: 'upload', state: 'queued'),
            jobJson('j2', kind: 'upload', state: 'queued'),
          ],
        }),
      });
      final jobs = await TransfersService(engine.invoke).addUpload(
        paths: ['/Users/me/a.txt', '/Users/me/Trip'],
        dest: 'local:home',
      );

      expect(jobs.map((job) => job.id), ['j1', 'j2']);
      expect(jsonDecode(engine.callsTo('transfersAddUpload').single.payload), {
        'paths': ['/Users/me/a.txt', '/Users/me/Trip'],
        'dest': 'local:home',
      });
    });

    test('download sends the sources and the folder', () async {
      final engine = FakeEngine({
        'transfersAddDownload': (_) => okEnvelope({
          'jobs': [jobJson('d1', kind: 'download', state: 'queued')],
        }),
      });
      await TransfersService(engine.invoke).addDownload(
        sources: ['conn:s3/brief.pdf'],
        folder: '/Users/me/Downloads',
      );

      expect(
        jsonDecode(engine.callsTo('transfersAddDownload').single.payload),
        {
          'sources': ['conn:s3/brief.pdf'],
          'folder': '/Users/me/Downloads',
        },
      );
    });

    test('a place carries its folder from the engine', () {
      final place = FileLocation.fromJson({
        'id': 'local:fabc0123456789',
        'kind': 'local',
        'backend': 'local',
        'capabilities': localCaps,
        'root': '/Users/me/Projects',
      });

      expect(place.root, '/Users/me/Projects');
      expect(place.isConnection, isFalse);
    });

    test('a job reads the skipped counts', () {
      final job = TransferJob.fromJson(
        _jobWith('j', skippedLinks: 2, skippedOwnFolders: 1),
      );

      expect(job.skippedLinks, 2);
      expect(job.skippedOwnFolders, 1);
    });
  });

  group('typed paths use the engine root', () {
    test(
      'a place added before the field existed opens by its absolute path',
      () async {
        final engine = FakeEngine({
          'list': (_) => okEnvelope({
            'locations': [
              locationJson('local:home', capabilities: localCaps),
              {
                ...locationJson(
                  'local:fabc0123456789',
                  capabilities: localCaps,
                ),
                'root': '/Users/me/Projects',
              },
            ],
          }),
        });
        final container = ProviderContainer(
          overrides: [
            // As slow as a real engine: nothing watches the list meanwhile.
            locationsServiceProvider.overrideWithValue(
              LocationsService((method, payload) async {
                await Future<void>.delayed(const Duration(milliseconds: 60));
                return engine.invoke(method, payload);
              }),
            ),
            filesPreferencesStoreProvider.overrideWithValue(_EmptyStore()),
          ],
        );
        addTearDown(container.dispose);

        final roots = await container.read(localPlaceRootsProvider.future);
        final typed = typedPathTo(
          _home,
          '/Users/me/Projects/Notes',
          roots: roots,
        );

        expect(roots.map((root) => root.folder), ['/Users/me/Projects']);
        expect(typed!.locationId, 'local:fabc0123456789/Notes');
      },
    );
  });

  group('drop modifiers', () {
    DraggedEntry dragged() => const DraggedEntry(
      entry: FileEntry(
        id: 'local:home/notes.md',
        name: 'notes.md',
        path: 'notes.md',
        isFolder: false,
        size: 6000,
      ),
      placeTitle: 'Home',
      placeId: 'local:home',
      folderId: 'local:home',
    );

    Future<DropEffect> effectWith(
      WidgetTester tester, {
      required TargetPlatform platform,
      required LogicalKeyboardKey key,
    }) async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await simulateKeyDownEvent(key);
      final effect = dropEffectFor(dragged(), _s3);
      await simulateKeyUpEvent(key);
      return effect;
    }

    testWidgets('Windows: Shift forces move and the Windows key does not', (
      tester,
    ) async {
      expect(
        await effectWith(
          tester,
          platform: TargetPlatform.windows,
          key: LogicalKeyboardKey.shiftLeft,
        ),
        DropEffect.move,
      );
      expect(
        await effectWith(
          tester,
          platform: TargetPlatform.windows,
          key: LogicalKeyboardKey.metaLeft,
        ),
        DropEffect.copy,
      );
    });

    testWidgets('Linux: Shift forces move and Ctrl forces copy', (
      tester,
    ) async {
      expect(
        await effectWith(
          tester,
          platform: TargetPlatform.linux,
          key: LogicalKeyboardKey.shiftLeft,
        ),
        DropEffect.move,
      );
      expect(
        await effectWith(
          tester,
          platform: TargetPlatform.linux,
          key: LogicalKeyboardKey.metaLeft,
        ),
        DropEffect.copy,
      );
    });

    testWidgets('macOS keeps the Cmd key as a move', (tester) async {
      expect(
        await effectWith(
          tester,
          platform: TargetPlatform.macOS,
          key: LogicalKeyboardKey.metaLeft,
        ),
        DropEffect.move,
      );
    });
  });

  group('open and fetch', () {
    testWidgets('a file on this device opens in place with the system app', (
      tester,
    ) async {
      final opener = _Opener()..install(tester);
      final engine = _engine(
        homeItems: [entryJson('notes.md', size: 6000)],
        more: {'localCopy': (_) => _copyOk('/Users/me/notes.md')},
      );
      await _pumpPhoneFolder(tester, path: _home, engine: engine);

      await _menuTap(tester, 'notes.md', 'Open');

      expect(opener.opened, ['/Users/me/notes.md']);
      final payload = jsonDecode(engine.callsTo('localCopy').single.payload);
      expect(payload['id'], 'local:home/notes.md');
      expect(payload['max_bytes'], 0);
    });

    testWidgets('a file on a connection is fetched with the cap, then opened', (
      tester,
    ) async {
      final opener = _Opener()..install(tester);
      final engine = _engine(
        more: {
          'listNext': (_) => okEnvelope({
            'items': [entryJson('brief.pdf', size: 2100000, parent: 'conn:s3')],
            'done': true,
          }),
          'localCopy': (_) => _copyOk('/cache/brief.pdf'),
        },
      );
      await _pumpPhoneFolder(tester, path: _s3, engine: engine);

      await _menuTap(tester, 'brief.pdf', 'Open');

      final payload = jsonDecode(engine.callsTo('localCopy').single.payload);
      expect(payload['max_bytes'], _openLimit);
      expect(opener.opened, ['/cache/brief.pdf']);
    });

    testWidgets(
      'a file above the cap offers Download, which picks a folder and queues',
      (tester) async {
        final opener = _Opener()..install(tester);
        final engine = _engine(
          more: {
            'listNext': (_) => okEnvelope({
              'items': [
                entryJson('film.mov', size: 900000000, parent: 'conn:s3'),
              ],
              'done': true,
            }),
            'localCopy': (_) => failEnvelope('TOO_LARGE'),
            'transfersAddDownload': (_) => okEnvelope({
              'jobs': [jobJson('d1', kind: 'download', state: 'queued')],
            }),
          },
        );
        await _pumpPhoneFolder(
          tester,
          path: _s3,
          engine: engine,
          overrides: [
            downloadFolderPickerProvider.overrideWithValue(
              () async => '/Users/me/Downloads',
            ),
          ],
        );

        await _menuTap(tester, 'film.mov', 'Open');
        expect(
          find.text('This file is too large to open here'),
          findsOneWidget,
        );
        expect(
          find.text('Download it to this device to open it.'),
          findsOneWidget,
        );
        await tester.tap(find.text('DOWNLOAD'));
        await _settle(tester);

        expect(opener.opened, isEmpty);
        expect(
          jsonDecode(engine.callsTo('transfersAddDownload').single.payload),
          {
            'sources': ['conn:s3/film.mov'],
            'folder': '/Users/me/Downloads',
          },
        );
      },
    );

    testWidgets('the item menu Download picks a folder and queues the copy', (
      tester,
    ) async {
      final engine = _engine(
        more: {
          'listNext': (_) => okEnvelope({
            'items': [entryJson('brief.pdf', size: 2100000, parent: 'conn:s3')],
            'done': true,
          }),
          'transfersAddDownload': (_) => okEnvelope({
            'jobs': [jobJson('d1', kind: 'download', state: 'queued')],
          }),
        },
      );
      await _pumpPhoneFolder(
        tester,
        path: _s3,
        engine: engine,
        overrides: [
          downloadFolderPickerProvider.overrideWithValue(
            () async => '/Users/me/Downloads',
          ),
        ],
      );

      await _menuTap(tester, 'brief.pdf', 'Download');

      expect(engine.callsTo('localCopy'), isEmpty);
      expect(
        jsonDecode(engine.callsTo('transfersAddDownload').single.payload),
        {
          'sources': ['conn:s3/brief.pdf'],
          'folder': '/Users/me/Downloads',
        },
      );
    });

    testWidgets('Not now leaves the too-large sheet without a download', (
      tester,
    ) async {
      final engine = _engine(
        more: {
          'listNext': (_) => okEnvelope({
            'items': [
              entryJson('film.mov', size: 900000000, parent: 'conn:s3'),
            ],
            'done': true,
          }),
          'localCopy': (_) => failEnvelope('TOO_LARGE'),
        },
      );
      await _pumpPhoneFolder(tester, path: _s3, engine: engine);

      await _menuTap(tester, 'film.mov', 'Open');
      await tester.tap(find.text('NOT NOW'));
      await _settle(tester);

      expect(engine.callsTo('transfersAddDownload'), isEmpty);
      expect(find.text('This file is too large to open here'), findsNothing);
    });

    for (final (way, size, close) in [
      (
        'Cancel',
        const Size(390, 844),
        (WidgetTester tester) => tester.tap(find.text('CANCEL')),
      ),
      (
        'Back',
        const Size(390, 844),
        (WidgetTester tester) => tester.binding.handlePopRoute(),
      ),
      (
        'the X',
        const Size(1280, 800),
        (WidgetTester tester) => tester.tap(find.byTooltip('Close')),
      ),
    ]) {
      testWidgets('$way stops a fetch and nothing opens or closes after it', (
        tester,
      ) async {
        final opener = _Opener()..install(tester);
        final engine = _engine(
          more: {
            'listNext': (_) => okEnvelope({
              'items': [
                entryJson('brief.pdf', size: 2100000, parent: 'conn:s3'),
              ],
              'done': true,
            }),
          },
        );
        final held = _HoldingCopies(engine);
        await _pump(
          tester,
          PhoneFolderScreen(path: _s3),
          engine: engine,
          size: size,
          invoke: held.invoke,
        );

        await _menuTap(tester, 'brief.pdf', 'Open');
        expect(find.text('Fetching “brief.pdf”…'), findsOneWidget);
        await close(tester);
        await _settle(tester);

        final requestId =
            jsonDecode(engine.callsTo('localCopy').single.payload)['request_id']
                as String;
        expect(engine.callsTo('localCopyCancel').single.payload, requestId);
        expect(find.text('Fetching “brief.pdf”…'), findsNothing);
        expect(find.byType(PhoneFolderScreen), findsOneWidget);
        expect(opener.opened, isEmpty);
      });
    }
  });

  group('preview', () {
    testWidgets('a picture opens the preview; other types open the menu', (
      tester,
    ) async {
      final engine = _engine(
        homeItems: [
          entryJson('photo.png', size: 2000),
          entryJson('notes.md', size: 6000),
        ],
        more: {'localCopy': (_) => _copyOk('/Users/me/photo.png')},
      );
      await _pumpPhoneFolder(tester, path: _home, engine: engine);

      await tester.tap(find.text('photo.png'));
      await _settle(tester);
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(find.text('photo.png'), findsWidgets);
      Navigator.of(tester.element(find.byType(InteractiveViewer))).pop();
      await _settle(tester);

      await tester.tap(find.text('notes.md'));
      await _settle(tester);
      expect(find.text('Copy to…'), findsOneWidget);
      expect(find.byType(InteractiveViewer), findsNothing);
    });

    testWidgets('Space on desktop previews the selected picture', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final engine = _engine(
        homeItems: [entryJson('photo.jpg', size: 2000)],
        more: {'localCopy': (_) => _copyOk('/Users/me/photo.jpg')},
      );
      await _pump(
        tester,
        const DesktopFilesView(),
        engine: engine,
        size: const Size(1280, 800),
        places: _places(),
      );
      await tester.tap(find.text('Home').first);
      await _settle(tester);
      await tester.tap(find.text('photo.jpg'));
      await _settle(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await _settle(tester);

      expect(find.byType(InteractiveViewer), findsOneWidget);
    });
  });

  group('upload', () {
    testWidgets('Upload queues one job per picked file into the open folder', (
      tester,
    ) async {
      final engine = _engine(
        more: {
          'transfersAddUpload': (_) => okEnvelope({
            'jobs': [
              jobJson('j1', kind: 'upload', state: 'queued'),
              jobJson('j2', kind: 'upload', state: 'queued'),
            ],
          }),
        },
      );
      await _pumpPhoneFolder(
        tester,
        path: _home,
        engine: engine,
        overrides: [
          uploadPickerProvider.overrideWithValue(
            ({required bool folder}) async => [
              '/Users/me/a.txt',
              '/Users/me/b.txt',
            ],
          ),
        ],
      );

      await tester.tap(find.byTooltip('Upload'));
      await _settle(tester);
      await tester.tap(find.text('Upload files…'));
      await _settle(tester);

      expect(jsonDecode(engine.callsTo('transfersAddUpload').single.payload), {
        'paths': ['/Users/me/a.txt', '/Users/me/b.txt'],
        'dest': 'local:home',
      });
    });

    testWidgets('Upload is hidden where the place is read-only', (
      tester,
    ) async {
      final engine = _engine();
      await _pumpPhoneFolder(tester, path: _ro, engine: engine);

      expect(find.byTooltip('Upload'), findsNothing);
      expect(find.byTooltip('New folder'), findsNothing);
    });

    testWidgets('files dropped from the system upload into the folder', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final engine = _engine(
        more: {
          'transfersAddUpload': (_) => okEnvelope({
            'jobs': [jobJson('j1', kind: 'upload', state: 'queued')],
          }),
        },
      );
      await _pump(
        tester,
        const DesktopFilesView(),
        engine: engine,
        size: const Size(1280, 800),
        places: _places(),
      );
      await tester.tap(find.text('Home').first);
      await _settle(tester);

      void drop() {
        final at = tester.getCenter(find.byType(DropTarget));
        tester.widget<DropTarget>(find.byType(DropTarget)).onDragDone!(
          DropDoneDetails(
            files: [DropItemFile('/Users/me/dropped.txt')],
            localPosition: at,
            globalPosition: at,
          ),
        );
      }

      // A sheet over the folder: the drop is not meant for it.
      await tester.tap(find.byTooltip('View, sort and filter'));
      await _settle(tester);
      drop();
      await _settle(tester);
      expect(engine.callsTo('transfersAddUpload'), isEmpty);
      Navigator.of(tester.element(find.text('View & sort'))).pop();
      await _settle(tester);

      drop();
      await _settle(tester);

      expect(jsonDecode(engine.callsTo('transfersAddUpload').single.payload), {
        'paths': ['/Users/me/dropped.txt'],
        'dest': 'local:home',
      });
    });
  });

  group('thumbnails', () {
    test('at most three fetches run at once and the rest wait', () async {
      final requests = <String>[];
      final queue = ThumbnailQueue(
        LocationsService((method, payload) {
          requests.add(jsonDecode(payload)['id'] as String);
          return Completer<Map<String, dynamic>>().future;
        }),
      );
      for (var i = 0; i < 5; i++) {
        unawaited(
          queue.request(
            FileEntry(
              id: 'local:home/p$i.png',
              name: 'p$i.png',
              path: 'p$i.png',
              isFolder: false,
              size: 1000,
            ),
            token: 't$i',
          ),
        );
      }
      await Future<void>.delayed(Duration.zero);

      expect(requests, [
        'local:home/p0.png',
        'local:home/p1.png',
        'local:home/p2.png',
      ]);
    });

    test(
      'a waiting thumbnail cancelled before it starts makes no call',
      () async {
        final requests = <String>[];
        final queue = ThumbnailQueue(
          LocationsService((method, payload) {
            requests.add(method);
            return Completer<Map<String, dynamic>>().future;
          }),
          limit: 1,
        );
        const entry = FileEntry(
          id: 'local:home/a.png',
          name: 'a.png',
          path: 'a.png',
          isFolder: false,
          size: 1000,
        );
        unawaited(queue.request(entry, token: 'first'));
        final waiting = queue.request(
          const FileEntry(
            id: 'local:home/b.png',
            name: 'b.png',
            path: 'b.png',
            isFolder: false,
            size: 1000,
          ),
          token: 'second',
        );
        queue.cancel('second');

        expect(await waiting, isNull);
        expect(requests, ['localCopy']);
      },
    );

    test('a running thumbnail cancelled stops its copy', () async {
      final calls = <FakeCall>[];
      final queue = ThumbnailQueue(
        LocationsService((method, payload) {
          calls.add(FakeCall(method, payload));
          return Completer<Map<String, dynamic>>().future;
        }),
      );
      unawaited(
        queue.request(
          const FileEntry(
            id: 'local:home/a.png',
            name: 'a.png',
            path: 'a.png',
            isFolder: false,
            size: 1000,
          ),
          token: 'running',
        ),
      );
      await Future<void>.delayed(Duration.zero);
      queue.cancel('running');
      await Future<void>.delayed(Duration.zero);

      expect(calls.map((call) => call.method), [
        'localCopy',
        'localCopyCancel',
      ]);
      expect(calls.last.payload, 'running');
    });

    test('only images under the cap get a request', () async {
      final calls = <String>[];
      final queue = ThumbnailQueue(
        LocationsService((method, payload) {
          calls.add(method);
          return Completer<Map<String, dynamic>>().future;
        }),
      );
      const folder = FileEntry(
        id: 'local:home/Trip',
        name: 'Trip',
        path: 'Trip',
        isFolder: true,
        size: 0,
      );
      const big = FileEntry(
        id: 'local:home/big.jpg',
        name: 'big.jpg',
        path: 'big.jpg',
        isFolder: false,
        size: 9 * 1024 * 1024,
      );
      const doc = FileEntry(
        id: 'local:home/doc.pdf',
        name: 'doc.pdf',
        path: 'doc.pdf',
        isFolder: false,
        size: 1000,
      );

      expect(await queue.request(folder, token: 'a'), isNull);
      expect(await queue.request(big, token: 'b'), isNull);
      expect(await queue.request(doc, token: 'c'), isNull);
      expect(calls, isEmpty);
    });

    testWidgets('a grid of pictures fetches only three at a time', (
      tester,
    ) async {
      final engine = FakeEngine();
      final held = _HoldingCopies(engine);
      final items = [
        for (var i = 0; i < 40; i++)
          FileEntry(
            id: 'local:home/p$i.png',
            name: 'p$i.png',
            path: 'p$i.png',
            isFolder: false,
            size: 1000,
          ),
      ];
      await _pump(
        tester,
        Scaffold(
          body: FilesTileGrid(
            entries: items,
            large: false,
            selection: const FileSelection(),
            onTap: (_) {},
            onLongPress: (_) {},
            onOpen: (_) {},
            onMenu: (_, _) {},
          ),
        ),
        engine: engine,
        size: const Size(400, 800),
        invoke: held.invoke,
      );

      final started = engine.calls.where((c) => c.method == 'localCopy');
      expect(started.length, 3);
      final ids = [
        for (final call in started) jsonDecode(call.payload)['id'] as String,
      ];
      expect(ids.toSet().length, 3);
      expect(ids.every((id) => items.any((item) => item.id == id)), isTrue);
    });
  });

  group('job notes', () {
    testWidgets('a job names skipped links and Syncter own folders', (
      tester,
    ) async {
      final engine = FakeEngine({
        'transfersList': (_) => okEnvelope({
          'jobs': [
            _jobWith('j1', skippedLinks: 2, skippedOwnFolders: 1),
            _jobWith('j2', skippedLinks: 1),
          ],
        }),
      });
      await _pump(
        tester,
        const Scaffold(body: TransfersView(desktop: true)),
        engine: engine,
        size: const Size(900, 700),
      );

      expect(
        find.textContaining(
          "2 links skipped (this place can't hold links) · Syncter's own folders were skipped.",
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining("1 link skipped (this place can't hold links)"),
        findsOneWidget,
      );
    });
  });
}
