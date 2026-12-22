import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/features/files/application/files_providers.dart';
import 'package:syncter/src/features/files/application/files_place_roots.dart';
import 'package:syncter/src/features/files/application/place_sections.dart';
import 'package:syncter/src/features/files/data/file_actions_service.dart';
import 'package:syncter/src/features/files/data/files_preferences_store.dart';
import 'package:syncter/src/features/files/data/transfers_service.dart';
import 'package:syncter/src/features/files/data/locations_service.dart';
import 'package:syncter/src/features/files/domain/dragged_entry.dart';
import 'package:syncter/src/features/files/domain/file_view.dart';
import 'package:syncter/src/features/files/domain/files_saved_state.dart';
import 'package:syncter/src/features/files/domain/folder_path.dart';
import 'package:syncter/src/features/files/domain/location_models.dart';
import 'package:syncter/src/features/files/domain/places.dart';
import 'package:syncter/src/features/files/domain/typed_path.dart';
import 'package:syncter/src/features/files/presentation/desktop_files_view.dart';
import 'package:syncter/src/features/files/presentation/files_action_sheets.dart';
import 'package:syncter/src/features/files/presentation/files_controls.dart';
import 'package:syncter/src/features/files/presentation/files_drag.dart';
import 'package:syncter/src/features/files/presentation/files_layouts.dart';

import 'files_test_support.dart';

class _MemoryStore implements FilesPreferencesStore {
  _MemoryStore([this.saved]);

  String? saved;

  @override
  Future<String?> read() async => saved;

  @override
  Future<void> write(String json) async => saved = json;
}

final _home = FolderPath([FolderRef(id: 'local:home/', title: 'Home')]);

List<PlaceSection> _places() => groupPlaces({
  PlaceGroup.thisDevice: [
    PlaceItem(key: 'local:home/', title: 'Home', target: FolderTarget(_home)),
  ],
});

/// Home holds a folder, a note and a photo; Documents holds the same names,
/// so a paste into it has something to land in.
FakeEngine _engine() => FakeEngine({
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
  'transfersAdd': (_) => okEnvelope(jobJson('job1')),
});

Future<void> _settle(WidgetTester tester, {int frames = 12}) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _pump(
  WidgetTester tester, {
  required FakeEngine engine,
  required FilesPreferencesStore store,
  List<LocalPlaceRoot> roots = const [],
  TargetPlatform platform = TargetPlatform.macOS,
}) async {
  debugDefaultTargetPlatformOverride = platform;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  tester.view.physicalSize = const Size(1440, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        filesPreferencesStoreProvider.overrideWithValue(store),
        placeSectionsProvider.overrideWith((ref) async => _places()),
        localPlaceRootsProvider.overrideWith((ref) async => roots),
        locationsServiceProvider.overrideWithValue(
          LocationsService(engine.invoke),
        ),
        transfersServiceProvider.overrideWithValue(
          TransfersService(engine.invoke),
        ),
        fileActionsServiceProvider.overrideWithValue(
          FileActionsService(engine.invoke),
        ),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.light,
        ),
        home: const DesktopFilesView(),
      ),
    ),
  );
  await _settle(tester);
  await tester.tap(find.text('Home').first);
  await _settle(tester);
}

/// Two quick taps: opens a desktop row.
Future<void> _doubleTap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pump(const Duration(milliseconds: 60));
  await tester.tap(finder);
}

/// Presses [keys] together: each goes down in order, then up in reverse.
Future<void> _press(WidgetTester tester, List<LogicalKeyboardKey> keys) async {
  for (final key in keys) {
    await tester.sendKeyDownEvent(key);
  }
  for (final key in keys.reversed) {
    await tester.sendKeyUpEvent(key);
  }
  await _settle(tester);
}

void main() {
  // Pure rules.
  group('drop rule with Ctrl', () {
    test('Ctrl forces copy on Windows and Linux only when it forces copy', () {
      expect(
        resolveDropEffect(
          samePlace: true,
          altPressed: false,
          moveModifierPressed: false,
          controlForcesCopy: true,
          controlPressed: true,
        ),
        DropEffect.copy,
      );
      expect(
        resolveDropEffect(
          samePlace: true,
          altPressed: false,
          moveModifierPressed: false,
          controlPressed: true,
        ),
        DropEffect.move,
      );
    });

    test('Alt still wins over Ctrl and Shift', () {
      expect(
        resolveDropEffect(
          samePlace: true,
          altPressed: true,
          moveModifierPressed: true,
          controlForcesCopy: true,
          controlPressed: true,
        ),
        DropEffect.copy,
      );
    });
  });

  group('typed path to a local place', () {
    const roots = [
      LocalPlaceRoot(
        place: FolderRef(id: 'local:home', title: 'Home'),
        folder: '/Users/example',
      ),
      LocalPlaceRoot(
        place: FolderRef(id: 'local:home/Work', title: 'Work'),
        folder: '/Users/example/Work',
      ),
    ];
    final current = FolderPath([
      FolderRef(id: 'local:home', title: 'Home'),
      FolderRef(id: 'local:home/Documents', title: 'Documents'),
    ]);

    test('an absolute path opens the innermost place that holds it', () {
      final inWork = typedPathTo(
        current,
        '/Users/example/Work/2026',
        roots: roots,
      )!;
      expect(inWork.place.id, 'local:home/Work');
      expect(typedPathText(inWork), '2026');
      final inHome = typedPathTo(
        current,
        '/Users/example/Music',
        roots: roots,
      )!;
      expect(inHome.place.id, 'local:home');
      expect(typedPathText(inHome), 'Music');
    });

    test('~/ reads from the home folder', () {
      final path = typedPathTo(
        current,
        '~/Music/x',
        roots: roots,
        home: '/Users/example',
      )!;
      expect(path.place.id, 'local:home');
      expect(typedPathText(path), 'Music/x');
    });

    test('an absolute path outside every place stays inside the place', () {
      final path = typedPathTo(current, '/elsewhere/x', roots: roots)!;
      expect(path.place.id, 'local:home');
      expect(typedPathText(path), 'elsewhere/x');
    });

    test('a relative path is still relative to the place', () {
      final path = typedPathTo(current, 'Notes', roots: roots)!;
      expect(typedPathText(path), 'Notes');
    });
  });

  group('saved view per place', () {
    test('options survive a save and load of the saved state', () {
      final state = FilesSavedState(
        placeViews: {
          'local:home': const FileViewOptions(
            layout: FilesLayout.mosaic,
            sort: FilesSort.sizeDesc,
            type: FilesTypeFilter.photos,
          ),
        },
      );
      final back = FilesSavedState.fromJson(
        jsonDecode(jsonEncode(state.toJson())) as Map<String, dynamic>,
      );
      final view = back.viewFor('local:home');
      expect(view.layout, FilesLayout.mosaic);
      expect(view.sort, FilesSort.sizeDesc);
      expect(view.type, FilesTypeFilter.photos);
      expect(back.viewFor('conn:s3').layout, FilesLayout.list);
    });
  });

  group('desktop shortcuts and Ctrl', () {
    testWidgets('Ctrl drop copies on Windows, not on macOS', (tester) async {
      Future<DropEffect> effectWith(TargetPlatform platform) async {
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        final effect = dropEffectFor(
          DraggedEntry(
            entry: const FileEntry(
              id: 'local:home/notes.md',
              name: 'notes.md',
              path: 'notes.md',
              isFolder: false,
              size: 0,
            ),
            placeTitle: 'Home',
            placeId: 'local:home',
            folderId: 'local:home',
          ),
          FolderPath([FolderRef(id: 'local:home', title: 'Home')]),
        );
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        return effect;
      }

      expect(await effectWith(TargetPlatform.windows), DropEffect.copy);
      expect(await effectWith(TargetPlatform.macOS), DropEffect.move);
    });

    testWidgets('a typed absolute path inside a place opens it', (
      tester,
    ) async {
      final engine = _engine();
      await _pump(
        tester,
        engine: engine,
        store: _MemoryStore(),
        roots: const [
          LocalPlaceRoot(
            place: FolderRef(id: 'local:home/', title: 'Home'),
            folder: '/Users/example',
          ),
        ],
      );
      await tester.tap(find.byType(FilesBreadcrumb));
      await _settle(tester);
      await tester.enterText(
        find.byKey(filesPathFieldKey),
        '/Users/example/Documents',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await _settle(tester);
      expect(
        engine.callsTo('listStart').last.payload,
        contains('local:home/Documents'),
      );
    });

    testWidgets(
      'an absolute path outside every place is read inside the place',
      (tester) async {
        final engine = _engine()..calls.clear();
        await _pump(tester, engine: engine, store: _MemoryStore());
        await tester.tap(find.byType(FilesBreadcrumb));
        await _settle(tester);
        await tester.enterText(find.byKey(filesPathFieldKey), '/nowhere/else');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await _settle(tester);
        // Read inside the place, the engine finds no such folder.
        expect(
          engine.callsTo('listStart').last.payload,
          contains('local:home/nowhere'),
        );
      },
    );

    testWidgets('View and sort are restored for the place after a rebuild', (
      tester,
    ) async {
      final store = _MemoryStore();
      await _pump(tester, engine: _engine(), store: store);
      await tester.tap(find.byTooltip('View, sort and filter'));
      await _settle(tester);
      await tester.tap(find.text('Name Z-A'));
      await _settle(tester);
      Navigator.of(tester.element(find.text('View & sort'))).pop();
      await _settle(tester);
      expect(store.saved, contains('place_views'));

      // A fresh screen reads the same store and starts in Z-A order.
      await tester.pumpWidget(const SizedBox.shrink());
      await _pump(tester, engine: _engine(), store: _MemoryStore(store.saved));
      expect(
        tester.getTopLeft(find.text('photo.jpg')).dy,
        lessThan(tester.getTopLeft(find.text('Documents')).dy),
      );
    });

    testWidgets('Cmd+A selects all, then Cmd+Backspace asks to delete them', (
      tester,
    ) async {
      await _pump(tester, engine: _engine(), store: _MemoryStore());
      await _press(tester, [
        LogicalKeyboardKey.metaLeft,
        LogicalKeyboardKey.keyA,
      ]);
      await _press(tester, [
        LogicalKeyboardKey.metaLeft,
        LogicalKeyboardKey.backspace,
      ]);
      expect(find.textContaining('3 items'), findsOneWidget);
    });

    testWidgets('Escape clears the selection before Delete', (tester) async {
      await _pump(tester, engine: _engine(), store: _MemoryStore());
      await tester.tap(find.text('notes.md'));
      await _settle(tester);
      await _press(tester, [LogicalKeyboardKey.escape]);
      await _press(tester, [
        LogicalKeyboardKey.metaLeft,
        LogicalKeyboardKey.backspace,
      ]);
      expect(find.textContaining('notes.md'), findsOneWidget);
      expect(find.textContaining('Move “'), findsNothing);
    });

    testWidgets('Enter renames on macOS, F2 renames on Windows', (
      tester,
    ) async {
      await _pump(tester, engine: _engine(), store: _MemoryStore());
      await tester.tap(find.text('notes.md'));
      await _settle(tester);
      await _press(tester, [LogicalKeyboardKey.enter]);
      expect(find.byKey(filesNameFieldKey), findsOneWidget);
      expect(
        tester
            .widget<EditableText>(
              find.descendant(
                of: find.byKey(filesNameFieldKey),
                matching: find.byType(EditableText),
              ),
            )
            .controller
            .text,
        'notes.md',
      );
    });

    testWidgets('F2 renames on Windows and Enter does not', (tester) async {
      await _pump(
        tester,
        engine: _engine(),
        store: _MemoryStore(),
        platform: TargetPlatform.windows,
      );
      await tester.tap(find.text('notes.md'));
      await _settle(tester);
      await _press(tester, [LogicalKeyboardKey.enter]);
      expect(find.byKey(filesNameFieldKey), findsNothing);
      await _press(tester, [LogicalKeyboardKey.f2]);
      expect(find.byKey(filesNameFieldKey), findsOneWidget);
    });

    testWidgets('Cmd+Shift+N opens the New folder sheet', (tester) async {
      await _pump(tester, engine: _engine(), store: _MemoryStore());
      await _press(tester, [
        LogicalKeyboardKey.metaLeft,
        LogicalKeyboardKey.shiftLeft,
        LogicalKeyboardKey.keyN,
      ]);
      expect(find.text('CREATE FOLDER'), findsOneWidget);
    });

    testWidgets('Cmd+X then Cmd+V moves the item into the open folder', (
      tester,
    ) async {
      final engine = _engine();
      await _pump(tester, engine: engine, store: _MemoryStore());
      await tester.tap(find.text('notes.md'));
      await _settle(tester);
      await _press(tester, [
        LogicalKeyboardKey.metaLeft,
        LogicalKeyboardKey.keyX,
      ]);
      await _doubleTap(tester, find.text('Documents').first);
      await _settle(tester);
      await _press(tester, [
        LogicalKeyboardKey.metaLeft,
        LogicalKeyboardKey.keyV,
      ]);
      final adds = engine.callsTo('transfersAdd');
      expect(adds, hasLength(1));
      expect(adds.single.payload, contains('"kind":"move"'));
      expect(adds.single.payload, contains('local:home/notes.md'));
      expect(adds.single.payload, contains('local:home/Documents'));
    });

    testWidgets('a copy paste keeps the clipboard for another paste', (
      tester,
    ) async {
      final engine = _engine();
      await _pump(tester, engine: engine, store: _MemoryStore());
      await tester.tap(find.text('notes.md'));
      await _settle(tester);
      await _press(tester, [
        LogicalKeyboardKey.metaLeft,
        LogicalKeyboardKey.keyC,
      ]);
      await _doubleTap(tester, find.text('Documents').first);
      await _settle(tester);
      await _press(tester, [
        LogicalKeyboardKey.metaLeft,
        LogicalKeyboardKey.keyV,
      ]);
      await _press(tester, [
        LogicalKeyboardKey.metaLeft,
        LogicalKeyboardKey.keyV,
      ]);
      final adds = engine.callsTo('transfersAdd');
      expect(adds, hasLength(2));
      expect(
        adds.every((call) => call.payload.contains('"kind":"copy"')),
        isTrue,
      );
    });

    testWidgets('shortcuts do not fire while the filter field has focus', (
      tester,
    ) async {
      await _pump(
        tester,
        engine: _engine(),
        store: _MemoryStore(),
        platform: TargetPlatform.windows,
      );
      await tester.tap(find.byKey(filesFilterFieldKey));
      await _settle(tester);
      await _press(tester, [
        LogicalKeyboardKey.controlLeft,
        LogicalKeyboardKey.keyA,
      ]);
      await _press(tester, [LogicalKeyboardKey.delete]);
      expect(find.textContaining('items'), findsNothing);
    });

    testWidgets('Columns: Cmd-click selects two, Cmd+Backspace deletes both', (
      tester,
    ) async {
      await _pump(tester, engine: _engine(), store: _MemoryStore());
      await tester.tap(find.byTooltip('View, sort and filter'));
      await _settle(tester);
      await tester.tap(find.text('Columns'));
      await _settle(tester);
      Navigator.of(tester.element(find.text('View & sort'))).pop();
      await _settle(tester);
      expect(find.byType(FilesColumnsView), findsOneWidget);

      await tester.tap(find.text('notes.md'));
      await _settle(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.tap(find.text('photo.jpg'));
      await _settle(tester);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await _settle(tester);
      await _press(tester, [
        LogicalKeyboardKey.metaLeft,
        LogicalKeyboardKey.backspace,
      ]);
      expect(find.textContaining('2 items'), findsOneWidget);
    });
  });
}
