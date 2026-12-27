import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/features/files/application/files_preferences.dart';
import 'package:syncter/src/features/files/application/files_providers.dart';
import 'package:syncter/src/features/files/application/place_sections.dart';
import 'package:syncter/src/features/files/data/files_preferences_store.dart';
import 'package:syncter/src/features/files/data/locations_service.dart';
import 'package:syncter/src/features/files/domain/dragged_entry.dart';
import 'package:syncter/src/features/files/domain/file_view.dart';
import 'package:syncter/src/features/files/domain/files_saved_state.dart';
import 'package:syncter/src/features/files/domain/folder_path.dart';
import 'package:syncter/src/features/files/domain/location_models.dart';
import 'package:syncter/src/features/files/domain/places.dart';
import 'package:syncter/src/features/files/domain/typed_path.dart';
import 'package:syncter/src/features/files/presentation/desktop_files_view.dart';
import 'package:syncter/src/features/files/presentation/files_controls.dart';
import 'package:syncter/src/features/files/presentation/files_drag.dart';
import 'package:syncter/src/features/files/presentation/files_layouts.dart';
import 'package:syncter/src/features/files/presentation/files_widgets.dart';
import 'package:syncter/src/features/files/presentation/phone_files_view.dart';
import 'package:syncter/src/features/permissions/data/storage_access_service.dart';

import 'files_test_support.dart';

class _RecordingStore implements FilesPreferencesStore {
  _RecordingStore([this.stored]);

  final String? stored;
  String? last;

  @override
  Future<String?> read() async => stored;

  @override
  Future<void> write(String json) async => last = json;
}

final _home = FolderPath([FolderRef(id: 'local:home', title: 'Home')]);

List<PlaceSection> _places() => groupPlaces({
  PlaceGroup.thisDevice: [
    PlaceItem(key: 'local:home', title: 'Home', target: FolderTarget(_home)),
  ],
});

FileEntry _file(String name, {int size = 0, DateTime? modified}) => FileEntry(
  id: 'local:home/$name',
  name: name,
  path: name,
  isFolder: false,
  size: size,
  modified: modified,
);

FileEntry _folder(String name) => FileEntry(
  id: 'local:home/$name',
  name: name,
  path: name,
  isFolder: true,
  size: 0,
);

/// Home holds a folder, a note and a photo. Every ID resolves as local.
FakeEngine _engine({Map<String, FakeHandler> more = const {}}) => FakeEngine({
  'resolve': (payload) => okEnvelope(
    locationJson(jsonDecode(payload)['id'] as String, capabilities: localCaps),
  ),
  'listStart': (_) => okEnvelope({
    'listing_id': 'l0123456789abcdef',
    'listed_at': '2026-12-20T00:00:00Z',
    'cached': false,
  }),
  'listNext': (_) => okEnvelope({
    'items': [
      entryJson('Documents', folder: true, modified: '2026-12-18T09:00:00Z'),
      entryJson('notes.md', size: 6000, modified: '2026-12-20T00:00:00Z'),
      entryJson('photo.jpg', size: 900, modified: '2026-12-01T00:00:00Z'),
    ],
    'done': true,
  }),
  ...more,
});

Future<void> _settle(WidgetTester tester, {int frames = 12}) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _pump(
  WidgetTester tester,
  Widget home, {
  required FakeEngine engine,
  required Size size,
  _RecordingStore? store,
  List<Override> overrides = const [],
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        filesPreferencesStoreProvider.overrideWithValue(
          store ?? _RecordingStore(),
        ),
        locationsServiceProvider.overrideWithValue(
          LocationsService(engine.invoke),
        ),
        if (overrides.isEmpty)
          placeSectionsProvider.overrideWith((ref) async => _places()),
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

/// Opens the desktop view, then opens Home from the sidebar.
Future<void> _openHomeOnDesktop(WidgetTester tester, FakeEngine engine) async {
  await _pump(
    tester,
    const DesktopFilesView(),
    engine: engine,
    size: const Size(1440, 900),
  );
  await tester.tap(find.text('Home').first);
  await _settle(tester);
}

/// Chooses a row in the "View & sort" sheet, then closes the sheet.
Future<void> _chooseInViewSheet(WidgetTester tester, String label) async {
  await tester.tap(find.byTooltip('View, sort and filter'));
  await _settle(tester);
  await tester.tap(find.text(label));
  await _settle(tester);
  Navigator.of(tester.element(find.text('View & sort'))).pop();
  await _settle(tester);
}

void main() {
  group('visible entries (sort, type, name filter)', () {
    final items = [
      _folder('Trips'),
      _file('b.txt', size: 300, modified: DateTime(2026, 1, 2)),
      _file('A.pdf', size: 900, modified: DateTime(2026, 3, 1)),
      _file('photo.jpg', size: 100, modified: DateTime(2025, 12, 1)),
    ];
    List<String> names(
      FilesSort sort, {
      FilesTypeFilter type = FilesTypeFilter.all,
      String query = '',
      List<FileEntry> from = const [],
    }) => [
      for (final e in visibleEntries(
        from.isEmpty ? items : from,
        sort: sort,
        type: type,
        nameQuery: query,
      ))
        e.name,
    ];

    test('name sorts ignore case, both directions', () {
      expect(names(FilesSort.nameAsc), [
        'A.pdf',
        'b.txt',
        'photo.jpg',
        'Trips',
      ]);
      expect(names(FilesSort.nameDesc), [
        'Trips',
        'photo.jpg',
        'b.txt',
        'A.pdf',
      ]);
    });

    test('size and date sorts', () {
      expect(names(FilesSort.sizeAsc), [
        'Trips',
        'photo.jpg',
        'b.txt',
        'A.pdf',
      ]);
      expect(names(FilesSort.sizeDesc), [
        'A.pdf',
        'b.txt',
        'photo.jpg',
        'Trips',
      ]);
      expect(names(FilesSort.newest), ['A.pdf', 'b.txt', 'photo.jpg', 'Trips']);
      expect(names(FilesSort.oldest), ['Trips', 'photo.jpg', 'b.txt', 'A.pdf']);
    });

    test('a type filter keeps its files and hides folders', () {
      expect(names(FilesSort.nameAsc, type: FilesTypeFilter.photos), [
        'photo.jpg',
      ]);
      expect(names(FilesSort.nameAsc, type: FilesTypeFilter.documents), [
        'A.pdf',
        'b.txt',
      ]);
      expect(
        names(
          FilesSort.nameAsc,
          type: FilesTypeFilter.other,
          from: [_file('model.bin'), _file('a.jpg'), _folder('Other')],
        ),
        ['model.bin'],
      );
    });

    test('the name filter ignores case and keeps matching folders', () {
      expect(names(FilesSort.nameAsc, query: 'TRIP'), ['Trips']);
      expect(names(FilesSort.nameAsc, query: '  pdf '), ['A.pdf']);
    });
  });

  group('drop effect', () {
    test('same place moves, another place copies', () {
      expect(
        resolveDropEffect(
          samePlace: true,
          altPressed: false,
          moveModifierPressed: false,
        ),
        DropEffect.move,
      );
      expect(
        resolveDropEffect(
          samePlace: false,
          altPressed: false,
          moveModifierPressed: false,
        ),
        DropEffect.copy,
      );
    });

    test('Alt forces copy and Cmd or Shift forces move', () {
      expect(
        resolveDropEffect(
          samePlace: true,
          altPressed: true,
          moveModifierPressed: false,
        ),
        DropEffect.copy,
      );
      expect(
        resolveDropEffect(
          samePlace: false,
          altPressed: false,
          moveModifierPressed: true,
        ),
        DropEffect.move,
      );
      // Alt wins when both are held.
      expect(
        resolveDropEffect(
          samePlace: false,
          altPressed: true,
          moveModifierPressed: true,
        ),
        DropEffect.copy,
      );
    });
  });

  group('typed path (editable breadcrumb)', () {
    test('segments build a path inside the same place', () {
      final path = typedFolderPath(_home, 'Work/2026')!;
      expect([for (final c in path.crumbs) c.title], ['Home', 'Work', '2026']);
      expect(path.locationId, 'local:home/Work/2026');
      expect(typedPathText(path), 'Work/2026');
    });

    test('empty, dot and dot-dot segments stay inside the place', () {
      final deep = typedFolderPath(_home, 'a//./b')!;
      expect(typedPathText(deep), 'a/b');
      expect(typedPathText(typedFolderPath(deep, '../..')!), '');
      expect(typedFolderPath(deep, '')!, _home);
    });

    test('This device has no place to type into', () {
      expect(typedFolderPath(FolderPath.thisDevice(), 'x'), isNull);
    });

    test('a slash inside a name is encoded, not split', () {
      expect(childLocationId('local:home', 'a/b'), 'local:home/a%2Fb');
    });
  });

  group('favourites order', () {
    test(
      'pins go last, a second toggle unpins, This device is never pinned',
      () {
        final a = FolderPath([
          FolderRef(id: 'local:home', title: 'Home'),
          FolderRef(id: 'local:home/a', title: 'a'),
        ]);
        final b = FolderPath([
          FolderRef(id: 'local:home', title: 'Home'),
          FolderRef(id: 'local:home/b', title: 'b'),
        ]);
        var saved = const FilesSavedState()
            .withFavouriteToggled(a)
            .withFavouriteToggled(b);
        expect(saved.favourites, [a, b]);
        expect(saved.isFavourite(a), isTrue);
        // A place that was renamed since keeps the pin.
        expect(
          saved.isFavourite(
            FolderPath([
              for (final crumb in a.crumbs)
                FolderRef(id: crumb.id, title: '${crumb.title} 2'),
            ]),
          ),
          isTrue,
        );

        saved = saved.withFavouriteToggled(a);
        expect(saved.favourites, [b]);
        expect(saved.isFavourite(a), isFalse);

        expect(
          const FilesSavedState()
              .withFavouriteToggled(FolderPath.thisDevice())
              .favourites,
          isEmpty,
        );
      },
    );
  });

  group('phone', () {
    testWidgets(
      'long-press selects, taps toggle, the menu acts on the selection',
      (tester) async {
        final engine = _engine();
        await _pump(
          tester,
          PhoneFilesView(),
          engine: engine,
          size: const Size(390, 844),
        );
        await tester.tap(find.text('Home'));
        await _settle(tester);

        await tester.longPress(find.text('notes.md'));
        await _settle(tester);
        expect(find.byType(Checkbox), findsNWidgets(3));
        expect(find.text('1 selected'), findsOneWidget);

        await tester.tap(find.text('photo.jpg'));
        await _settle(tester);
        expect(find.text('2 selected'), findsOneWidget);

        await tester.tap(find.byTooltip('More'));
        await _settle(tester);
        expect(find.text('Copy to…'), findsOneWidget);
        expect(find.text('Move to…'), findsOneWidget);
        expect(find.text('Rename'), findsNothing);
        expect(find.text('Move to Trash'), findsOneWidget);
      },
    );

    testWidgets('Columns shows the folders beside the open one as tabs', (
      tester,
    ) async {
      final folders = {
        'local:home': ['Documents', 'Photos'],
        'local:home/Documents': <String>[],
        'local:home/Photos': <String>[],
      };
      await _pump(
        tester,
        const PhoneFilesView(),
        engine: _engine(
          more: {
            'listStart': (payload) => okEnvelope({
              'listing_id': jsonDecode(payload)['id'],
              'cached': false,
            }),
            // The listing carries the folder's ID.
            'listNext': (id) {
              return okEnvelope({
                'items': [
                  for (final name in folders[id]!)
                    entryJson(name, folder: true, parent: id),
                  entryJson('in ${id.split('/').last}.md', parent: id),
                ],
                'done': true,
              });
            },
          },
        ),
        size: const Size(390, 844),
      );
      await tester.tap(find.text('Home'));
      await _settle(tester);
      await _chooseInViewSheet(tester, 'Columns');
      expect(find.byType(Tab), findsNothing, reason: 'nothing is beside it');

      await tester.tap(find.text('Documents'));
      await _settle(tester);
      expect(find.widgetWithText(Tab, 'Documents'), findsOneWidget);
      expect(find.text('in Documents.md'), findsOneWidget);

      await tester.tap(find.widgetWithText(Tab, 'Photos'));
      await _settle(tester);
      expect(find.text('in Photos.md'), findsOneWidget);
      expect(find.text('in Documents.md'), findsNothing);

      await tester.fling(find.text('in Photos.md'), const Offset(200, 0), 900);
      await _settle(tester);
      expect(find.text('in Documents.md'), findsOneWidget);

      // Back goes up, not through the tabs.
      await tester.tap(find.byTooltip('Back'));
      await _settle(tester);
      expect(find.text('in local:home.md'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('tapping a file with no preview opens its item menu', (
      tester,
    ) async {
      final engine = _engine();
      await _pump(
        tester,
        PhoneFilesView(),
        engine: engine,
        size: const Size(390, 844),
      );
      await tester.tap(find.text('Home'));
      await _settle(tester);

      await tester.tap(find.text('notes.md'));
      await _settle(tester);
      expect(find.text('Copy to…'), findsOneWidget);
      expect(find.text('Rename'), findsOneWidget);
    });

    testWidgets('a folder menu pins it to Favourites and the pin is saved', (
      tester,
    ) async {
      final engine = _engine();
      final store = _RecordingStore();
      await _pump(
        tester,
        PhoneFolderScreen(path: _home),
        engine: engine,
        size: const Size(390, 844),
        store: store,
      );

      await tester.longPress(find.text('Documents'));
      await _settle(tester);
      await tester.tap(find.byTooltip('More'));
      await _settle(tester);
      await tester.tap(find.text('Add to Favourites'));
      await _settle(tester);

      expect(store.last, isNotNull, reason: 'pin was not saved');
      expect(store.last, contains('"favourites"'));
      expect(store.last, contains('Documents'));
    });

    testWidgets('a favourite whose folder is gone can be removed', (
      tester,
    ) async {
      final gone = _home.child(
        const FolderRef(id: 'local:home/Gone', title: 'Gone'),
      );
      final store = _RecordingStore(
        jsonEncode(FilesSavedState(favourites: [gone, _home]).toJson()),
      );
      await _pump(
        tester,
        const PhoneFilesView(),
        engine: _engine(more: {'resolve': (_) => failEnvelope('NOT_FOUND')}),
        size: const Size(390, 844),
        store: store,
        overrides: [
          placeSectionsProvider.overrideWith(
            (ref) async => groupPlaces({
              PlaceGroup.favourites: [
                for (final path in (await ref.watch(
                  filesPreferencesProvider.future,
                )).favourites)
                  PlaceItem(
                    key: 'favourite:${path.locationId}',
                    title: path.current.title,
                    target: FolderTarget(path),
                  ),
              ],
            }),
          ),
        ],
      );

      await tester.longPress(find.text('Gone'));
      await _settle(tester);
      await tester.tap(find.text('Remove from Favourites'));
      await _settle(tester);

      expect(find.text('Gone'), findsNothing);
      expect(store.last, isNot(contains('Gone')));
      expect(store.last, contains('Home'));
    });

    testWidgets('an added folder can be taken off the places, others cannot', (
      tester,
    ) async {
      var listed = const ['local:home', 'local:a1b2'];
      final engine = _engine(
        more: {
          'removeLocal': (_) {
            listed = const ['local:home'];
            return okEnvelope();
          },
        },
      );
      final work = FolderPath([
        const FolderRef(id: 'local:a1b2', title: 'Work'),
      ]);
      final store = _RecordingStore(
        jsonEncode(
          FilesSavedState(
            favourites: [
              work.child(const FolderRef(id: 'local:a1b2/x', title: 'x')),
            ],
            recent: [work, _home],
            folderNames: const {'local:a1b2': 'Work'},
          ).toJson(),
        ),
      );
      await _pump(
        tester,
        const DesktopFilesView(),
        engine: engine,
        size: const Size(1280, 900),
        store: store,
        overrides: [
          placeSectionsProvider.overrideWith(
            (ref) async => groupPlaces({
              PlaceGroup.thisDevice: [
                for (final id in listed)
                  PlaceItem(
                    key: id,
                    title: id == 'local:home' ? 'Home' : 'Work',
                    target: FolderTarget(
                      FolderPath([
                        FolderRef(
                          id: id,
                          title: id == 'local:home' ? 'Home' : 'Work',
                        ),
                      ]),
                    ),
                  ),
              ],
            }),
          ),
        ],
      );

      Finder place(String title) => find.widgetWithText(PlaceRow, title).first;

      await tester.tap(place('Home'), buttons: kSecondaryButton);
      await _settle(tester);
      expect(find.text('Remove from Files'), findsNothing);

      await tester.tap(place('Work'), buttons: kSecondaryButton);
      await _settle(tester);
      await tester.tap(find.text('Remove from Files'));
      await _settle(tester);

      expect(
        engine.callsTo('removeLocal').single.payload,
        '{"id":"local:a1b2"}',
      );
      expect(find.widgetWithText(PlaceRow, 'Work'), findsNothing);
      expect(
        find.text('Removed from Files. The folder itself was not changed.'),
        findsOneWidget,
      );
      final saved = FilesSavedState.fromJson(
        jsonDecode(store.last!) as Map<String, dynamic>,
      );
      expect(saved.favourites, isEmpty);
      expect(saved.recent, [_home]);
      expect(saved.folderNames, isEmpty);
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('the filter field keeps only matching names', (tester) async {
      final engine = _engine();
      await _pump(
        tester,
        PhoneFolderScreen(path: _home),
        engine: engine,
        size: const Size(390, 844),
      );
      expect(find.text('Documents'), findsOneWidget);

      await tester.enterText(find.byKey(filesFilterFieldKey), 'note');
      await _settle(tester);
      expect(find.text('notes.md'), findsOneWidget);
      expect(find.text('Documents'), findsNothing);
      expect(find.text('photo.jpg'), findsNothing);

      await tester.enterText(find.byKey(filesFilterFieldKey), 'zzz');
      await _settle(tester);
      expect(find.text('No matching items'), findsOneWidget);
    });

    testWidgets('Android without file access shows the amber notice', (
      tester,
    ) async {
      const channel = MethodChannel('test.syncter.storage_access');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            channel,
            (call) async => {'state': 'denied'},
          );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      await _pump(
        tester,
        PhoneFolderScreen(path: _home),
        engine: _engine(),
        size: const Size(390, 844),
        overrides: [
          storageAccessServiceProvider.overrideWithValue(
            StorageAccessService(
              channel: channel,
              platform: TargetPlatform.android,
              isWeb: false,
            ),
          ),
        ],
      );

      expect(find.text('Allow access to your files'), findsOneWidget);
      expect(
        find.text('Android hides your folders until you allow it.'),
        findsOneWidget,
      );
    });
  });

  group('desktop', () {
    testWidgets('a typed path inside the place opens that folder', (
      tester,
    ) async {
      final engine = _engine();
      await _openHomeOnDesktop(tester, engine);

      await tester.tap(find.byType(FilesBreadcrumb));
      await _settle(tester);
      expect(find.byKey(filesPathFieldKey), findsOneWidget);

      await tester.enterText(find.byKey(filesPathFieldKey), 'Documents');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await _settle(tester);

      expect(
        engine.callsTo('listStart').last.payload,
        contains('local:home/Documents'),
      );
      expect(find.byKey(filesPathFieldKey), findsNothing);
    });

    testWidgets('a wrong typed path shows the folder-gone state', (
      tester,
    ) async {
      final engine = _engine(
        more: {
          'listStart': (payload) =>
              jsonDecode(payload)['id'] == 'local:home/missing'
              ? failEnvelope('NOT_FOUND')
              : okEnvelope({
                  'listing_id': 'l0123456789abcdef',
                  'listed_at': '2026-12-20T00:00:00Z',
                  'cached': false,
                }),
        },
      );
      await _openHomeOnDesktop(tester, engine);

      await tester.tap(find.byType(FilesBreadcrumb));
      await _settle(tester);
      await tester.enterText(find.byKey(filesPathFieldKey), 'missing');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await _settle(tester);

      expect(find.text("This folder isn't there any more"), findsOneWidget);
    });

    testWidgets(
      'View & sort reorders rows and switches to Mosaic and Columns',
      (tester) async {
        final engine = _engine();
        await _openHomeOnDesktop(tester, engine);

        await _chooseInViewSheet(tester, 'Name Z-A');
        expect(
          tester.getTopLeft(find.text('photo.jpg')).dy,
          lessThan(tester.getTopLeft(find.text('Documents')).dy),
        );
        await _chooseInViewSheet(tester, 'Name A-Z');

        await _chooseInViewSheet(tester, 'Mosaic');
        expect(find.byType(FilesTileGrid), findsOneWidget);

        await _chooseInViewSheet(tester, 'Columns');
        expect(find.byType(FilesColumnsView), findsOneWidget);
        await tester.tap(find.text('Documents').last);
        await _settle(tester);
        expect(
          engine.callsTo('listStart').last.payload,
          contains('local:home/Documents'),
        );
      },
    );

    testWidgets(
      'a Cmd-click adds to the selection; the row menu then acts on all',
      (tester) async {
        final engine = _engine();
        await _openHomeOnDesktop(tester, engine);

        await tester.tap(find.text('notes.md'));
        await _settle(tester);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.tap(find.text('photo.jpg'));
        await _settle(tester);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await _settle(tester);

        // Rows sort as Documents, notes.md, photo.jpg: notes.md is the second.
        await tester.tap(find.byTooltip('More').at(1));
        await _settle(tester);
        expect(find.text('Copy to…'), findsOneWidget);
        expect(find.text('Rename'), findsNothing);
      },
    );

    testWidgets('a drag shows Copy or Move by place and modifier', (
      tester,
    ) async {
      Future<String?> dragTo({
        required FolderPath from,
        required FolderPath dest,
        List<LogicalKeyboardKey> keys = const [],
      }) async {
        String? effect;
        final entry = _file('notes.md');
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Row(
                children: [
                  Draggable<DraggedEntry>(
                    data: DraggedEntry(
                      entry: entry,
                      placeTitle: from.place.title,
                      placeId: from.place.id,
                      folderId: from.locationId,
                    ),
                    feedback: const SizedBox.shrink(),
                    child: const SizedBox(
                      key: ValueKey('source'),
                      width: 120,
                      height: 120,
                      child: Text('source'),
                    ),
                  ),
                  SizedBox(
                    width: 300,
                    height: 300,
                    child: FilesDropZone(
                      dest: dest,
                      onDrop: (drag, value) => effect = value.name,
                      child: const SizedBox.expand(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        for (final key in keys) {
          await tester.sendKeyDownEvent(key);
        }
        final gesture = await tester.startGesture(
          tester.getCenter(find.byKey(const ValueKey('source'))),
          kind: PointerDeviceKind.mouse,
        );
        await gesture.moveBy(const Offset(40, 0));
        await tester.pump();
        await gesture.moveTo(tester.getCenter(find.byType(FilesDropZone)));
        await tester.pump();
        final hint = find.textContaining(' here');
        final label = hint.evaluate().isEmpty
            ? null
            : (tester.widget(hint) as Text).data;
        await gesture.up();
        await tester.pump();
        for (final key in keys.reversed) {
          await tester.sendKeyUpEvent(key);
        }
        return label == null ? null : '$label|${effect ?? ''}';
      }

      final otherPlace = FolderPath([
        FolderRef(id: 'conn:s3', title: 'Work S3'),
      ]);
      final sameFolderOtherName = FolderPath([
        FolderRef(id: 'local:home', title: 'Home'),
        FolderRef(id: 'local:home/Documents', title: 'Documents'),
      ]);
      expect(await dragTo(from: _home, dest: otherPlace), 'Copy here|copy');
      expect(
        await dragTo(
          from: _home,
          dest: otherPlace,
          keys: [LogicalKeyboardKey.altLeft],
        ),
        'Copy here|copy',
      );
      expect(
        await dragTo(
          from: _home,
          dest: sameFolderOtherName,
          keys: [LogicalKeyboardKey.metaLeft],
        ),
        'Move here|move',
      );
      expect(
        await dragTo(from: _home, dest: sameFolderOtherName),
        'Move here|move',
      );
      // Dropping into the folder the entry already sits in does nothing.
      expect(await dragTo(from: _home, dest: _home), isNull);
    });
  });
}
