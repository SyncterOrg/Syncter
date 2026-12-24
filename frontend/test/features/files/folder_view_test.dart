import 'dart:async';
import 'dart:convert';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/notifications/root_navigator_key.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_button.dart';
import 'package:syncter/src/core/widgets/tone/tone_row.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/dashboard/domain/snapshot_summary.dart';
import 'package:syncter/src/features/files/application/backup_places.dart';
import 'package:syncter/src/features/files/application/files_clipboard.dart';
import 'package:syncter/src/features/files/application/files_preferences.dart';
import 'package:syncter/src/features/files/application/files_providers.dart';
import 'package:syncter/src/features/files/application/files_view_options.dart';
import 'package:syncter/src/features/files/application/files_workspace.dart';
import 'package:syncter/src/features/files/application/pair_storage_name.dart';
import 'package:syncter/src/features/files/application/sync_pair_place.dart';
import 'package:syncter/src/features/files/data/file_actions_service.dart';
import 'package:syncter/src/features/files/data/files_preferences_store.dart';
import 'package:syncter/src/features/files/data/locations_service.dart';
import 'package:syncter/src/features/files/data/transfers_service.dart';
import 'package:syncter/src/features/files/domain/dragged_entry.dart';
import 'package:syncter/src/features/files/domain/file_selection.dart';
import 'package:syncter/src/features/files/domain/file_view.dart';
import 'package:syncter/src/features/files/domain/folder_path.dart';
import 'package:syncter/src/features/files/domain/location_models.dart';
import 'package:syncter/src/features/files/presentation/files_errors.dart';
import 'package:syncter/src/features/files/presentation/backup_time_strip.dart';
import 'package:syncter/src/features/files/presentation/destination_picker.dart';
import 'package:syncter/src/features/files/presentation/files_batch.dart';
import 'package:syncter/src/features/files/presentation/files_controls.dart';
import 'package:syncter/src/features/files/presentation/files_drag.dart';
import 'package:syncter/src/features/files/presentation/files_thumbnail.dart';
import 'package:syncter/src/features/files/presentation/folder_entries_view.dart';
import 'package:syncter/src/features/files/presentation/pair_place_header.dart';

import 'files_test_support.dart';

class _MemoryStore implements FilesPreferencesStore {
  String? saved;

  @override
  Future<String?> read() async => saved;

  @override
  Future<void> write(String json) async => saved = json;
}

final _home = FolderPath([FolderRef(id: 'local:home', title: 'Home')]);

/// The folders of the test, by location ID. Home holds Documents, which holds
/// Taxes; each folder has two files of its own.
Map<String, List<Map<String, dynamic>>> _tree() => {
  'local:home': [
    entryJson('Documents', folder: true),
    entryJson('notes.md', size: 6000),
    entryJson('photo.jpg', size: 900),
    entryJson('summary.pdf', size: 1200),
  ],
  'local:home/Documents': [
    entryJson('Taxes', folder: true, parent: 'local:home/Documents'),
    entryJson('draft.md', size: 10, parent: 'local:home/Documents'),
    entryJson('letter.md', size: 20, parent: 'local:home/Documents'),
  ],
  'local:home/Documents/Taxes': [
    entryJson('2025.pdf', size: 10, parent: 'local:home/Documents/Taxes'),
    entryJson('2026.pdf', size: 20, parent: 'local:home/Documents/Taxes'),
  ],
};

/// An engine that lists [tree]. [failing] names items whose delete or
/// transfer fails, with the code.
FakeEngine _engine(
  Map<String, List<Map<String, dynamic>>> tree, {
  Map<String, String> failing = const {},
  Map<String, FakeHandler> more = const {},
}) {
  String? failureOf(String id) => failing[id.split('/').last];
  return FakeEngine({
    'resolve': (payload) {
      final id = jsonDecode(payload)['id'] as String;
      return okEnvelope(locationJson(id, capabilities: localCaps));
    },
    // The listing ID is the folder itself, so the next call finds its items.
    'listStart': (payload) =>
        okEnvelope({'listing_id': jsonDecode(payload)['id'], 'cached': false}),
    'listNext': (payload) =>
        okEnvelope({'items': tree[payload] ?? const <Object>[], 'done': true}),
    'newFolder': (payload) =>
        okEnvelope(entryJson(jsonDecode(payload)['name'] as String)),
    'delete': (payload) {
      final code = failureOf(jsonDecode(payload)['id'] as String);
      return code == null ? okEnvelope() : failEnvelope(code);
    },
    'transfersAdd': (payload) {
      final source = jsonDecode(payload)['source'] as String;
      final code = failureOf(source);
      return code == null
          ? okEnvelope(jobJson('job-$source', source: source, state: 'queued'))
          : failEnvelope(code);
    },
    ...more,
  });
}

/// The folder a payload's `dest` or `parent` names, for each call.
List<Object?> _sent(FakeEngine engine, String method, String key) => [
  for (final call in engine.callsTo(method))
    (jsonDecode(call.payload) as Map)[key],
];

Future<void> _settle(WidgetTester tester, {int frames = 12}) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  required FakeEngine engine,
  FolderPath? path,
  bool desktop = true,
  FileViewOptions options = const FileViewOptions(),
  void Function(FolderPath)? onReplace,
}) async {
  final open = path ?? _home;
  debugDefaultTargetPlatformOverride = desktop
      ? TargetPlatform.macOS
      : TargetPlatform.android;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  tester.view.physicalSize = desktop
      ? const Size(1100, 800)
      : const Size(360, 780);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [
      filesPreferencesStoreProvider.overrideWithValue(_MemoryStore()),
      locationsServiceProvider.overrideWithValue(
        LocationsService(engine.invoke),
      ),
      transfersServiceProvider.overrideWithValue(
        TransfersService(engine.invoke),
      ),
      fileActionsServiceProvider.overrideWithValue(
        FileActionsService(engine.invoke),
      ),
      syncPairPlaceProvider.overrideWith((ref, id) async => null),
      syncPairLastSyncedProvider.overrideWith((ref, id) async => null),
      pairStorageNameProvider.overrideWith((ref, id) async => 'Work S3'),
      backupTimelineProvider.overrideWith(
        (ref, token) async => BackupTimeline(
          repository: RepositoryConfig(
            id: 'backup-1',
            name: 'MacBook Pro',
            path: '/Users/me/Backups',
          ),
          snapshots: [
            SnapshotSummary(id: 'c3d4', time: DateTime.utc(2026, 12, 12, 9)),
            SnapshotSummary(id: 'b2c3', time: DateTime.utc(2026, 11, 28, 9)),
            SnapshotSummary(id: 'a1b2', time: DateTime.utc(2026, 11, 2, 9)),
          ],
        ),
      ),
    ],
  );
  addTearDown(container.dispose);
  await container.read(filesPreferencesProvider.future);
  container.listen(
    filesViewOptionsControllerProvider(open.place.id),
    (_, _) {},
  );
  final view = container.read(
    filesViewOptionsControllerProvider(open.place.id).notifier,
  );
  view.setLayout(options.layout);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.light,
        ),
        home: Scaffold(
          body: Consumer(
            builder: (context, ref, _) => FilesDropZone(
              dest: open,
              onDrop: (drag, effect) =>
                  dropEntry(context, ref, drag, open, effect),
              child: FolderEntriesView(
                path: open,
                desktop: desktop,
                onOpenFolder: (_) {},
                onReplaceFolder: onReplace,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await _settle(tester);
  return container;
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

const _command = LogicalKeyboardKey.metaLeft;

Finder _button(String label) => find.byWidgetPredicate(
  (widget) => widget is ToneButton && widget.label == label,
);

Future<void> _commandTap(WidgetTester tester, String name) async {
  await tester.sendKeyDownEvent(_command);
  await tester.tap(find.text(name));
  await tester.sendKeyUpEvent(_command);
  await _settle(tester);
}

/// Drags the row [name] to [to] with the mouse.
Future<void> _drag(WidgetTester tester, String name, Offset to) async {
  final gesture = await tester.startGesture(
    tester.getCenter(find.text(name)),
    kind: PointerDeviceKind.mouse,
  );
  await gesture.moveBy(const Offset(30, 0));
  await tester.pump();
  await gesture.moveTo(to);
  await tester.pump();
  await gesture.up();
  await _settle(tester);
}

/// Opens Documents, then Taxes, in Columns.
Future<ProviderContainer> _pumpTwoColumnsDeep(
  WidgetTester tester,
  FakeEngine engine,
) async {
  final container = await _pump(
    tester,
    engine: engine,
    options: const FileViewOptions(layout: FilesLayout.columns),
  );
  await tester.tap(find.text('Documents'));
  await _settle(tester);
  await tester.tap(find.text('Taxes'));
  await _settle(tester);
  await tester.tap(find.text('2025.pdf'));
  await _settle(tester);
  return container;
}

void main() {
  group('Columns', () {
    testWidgets('paste and New folder use the column of the selection', (
      tester,
    ) async {
      final engine = _engine(_tree());
      final container = await _pumpTwoColumnsDeep(tester, engine);
      container.read(filesClipboardControllerProvider.notifier).copy([
        DraggedEntry(
          entry: FileEntry.fromJson(entryJson('a.txt', parent: 'conn:s3')),
          placeTitle: 'Work S3',
          placeId: 'conn:s3',
          folderId: 'conn:s3',
        ),
      ]);

      await _press(tester, [_command, LogicalKeyboardKey.keyV]);
      expect(_sent(engine, 'transfersAdd', 'dest'), [
        'local:home/Documents/Taxes',
      ]);

      await _press(tester, [
        _command,
        LogicalKeyboardKey.shiftLeft,
        LogicalKeyboardKey.keyN,
      ]);
      await tester.enterText(find.byType(EditableText).last, 'New');
      await _settle(tester);
      await tester.tap(_button('Create folder'));
      await _settle(tester);
      expect(_sent(engine, 'newFolder', 'parent'), [
        'local:home/Documents/Taxes',
      ]);
    });

    testWidgets('a folder that cannot be read says why', (tester) async {
      final engine = _engine(
        _tree(),
        more: {
          'listStart': (payload) {
            final id = jsonDecode(payload)['id'] as String;
            return id.endsWith('/Documents')
                ? failEnvelope('NO_PERMISSION')
                : okEnvelope({'listing_id': id, 'cached': false});
          },
        },
      );
      await _pump(
        tester,
        engine: engine,
        options: const FileViewOptions(layout: FilesLayout.columns),
      );
      await tester.tap(find.text('Documents'));
      await _settle(tester);
      expect(
        find.text(
          filesErrorMessage(const LocationsException('NO_PERMISSION', '')),
        ),
        findsOneWidget,
      );
    });

    testWidgets('arrow keys and Select all stay in the column', (tester) async {
      final engine = _engine(_tree());
      await _pumpTwoColumnsDeep(tester, engine);

      await _press(tester, [LogicalKeyboardKey.arrowDown]);
      await _press(tester, [_command, LogicalKeyboardKey.backspace]);
      expect(find.textContaining('2026.pdf'), findsNWidgets(2));
      await tester.tap(_button('Not now'));
      await _settle(tester);

      await tester.tap(find.text('2025.pdf'));
      await _settle(tester);
      await _press(tester, [_command, LogicalKeyboardKey.keyA]);
      await _press(tester, [_command, LogicalKeyboardKey.backspace]);
      expect(find.textContaining('2 items'), findsOneWidget);
    });

    testWidgets('a drop lands in the column under the pointer', (tester) async {
      final engine = _engine(_tree());
      await _pumpTwoColumnsDeep(tester, engine);

      // Below the rows of the second column, then beside the last column.
      final second = tester.getCenter(find.text('draft.md'));
      await _drag(tester, 'photo.jpg', Offset(second.dx, 600));
      await _drag(tester, 'photo.jpg', const Offset(1050, 600));
      expect(_sent(engine, 'transfersAdd', 'dest'), [
        'local:home/Documents',
        'local:home/Documents/Taxes',
      ]);
    });

    testWidgets('a drag let go in its own column does nothing', (tester) async {
      final engine = _engine(_tree());
      await _pumpTwoColumnsDeep(tester, engine);

      final own = tester.getCenter(find.text('letter.md'));
      await _drag(tester, 'draft.md', Offset(own.dx, 600));
      expect(engine.callsTo('transfersAdd'), isEmpty);
    });

    testWidgets('files from the system land once, in the column under them', (
      tester,
    ) async {
      final engine = _engine(
        _tree(),
        more: {
          'transfersAddUpload': (_) => okEnvelope({'jobs': <Object>[]}),
        },
      );
      await _pumpTwoColumnsDeep(tester, engine);

      final at = tester.getCenter(find.text('draft.md'));
      // The system announces a drop to every zone.
      for (final zone in tester.widgetList<DropTarget>(
        find.byType(DropTarget),
      )) {
        zone.onDragDone!(
          DropDoneDetails(
            files: [DropItemFile('/Users/me/dropped.txt')],
            localPosition: at,
            globalPosition: at,
          ),
        );
      }
      await _settle(tester);
      expect(_sent(engine, 'transfersAddUpload', 'dest'), [
        'local:home/Documents',
      ]);
    });
  });

  group('several items', () {
    testWidgets('a delete goes on past a failure and names what is left', (
      tester,
    ) async {
      final engine = _engine(
        _tree(),
        failing: {'notes.md': 'CAPABILITY_DENIED'},
      );
      await _pump(tester, engine: engine);
      await tester.tap(find.text('notes.md'));
      await _settle(tester);
      await _commandTap(tester, 'photo.jpg');
      await _commandTap(tester, 'summary.pdf');
      await _press(tester, [_command, LogicalKeyboardKey.backspace]);
      await tester.tap(_button('Move to Trash'));
      await _settle(tester);

      expect(_sent(engine, 'delete', 'id'), [
        'local:home/notes.md',
        'local:home/photo.jpg',
        'local:home/summary.pdf',
      ]);
      expect(
        find.text("2 of 3 deleted. This place doesn't allow that."),
        findsOneWidget,
      );
      expect(find.text('Not deleted: notes.md'), findsOneWidget);
    });

    testWidgets('a failure after the folder was left is still shown', (
      tester,
    ) async {
      final inFolder = ValueNotifier(true);
      addTearDown(inFolder.dispose);
      late BuildContext folder;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppThemeBuilder.build(
            preset: AppThemeCatalog.presets.first,
            brightness: Brightness.light,
          ),
          home: KeyedSubtree(
            key: rootToastAnchorKey,
            child: ValueListenableBuilder(
              valueListenable: inFolder,
              builder: (_, shown, _) => !shown
                  ? const SizedBox()
                  : Builder(
                      builder: (context) {
                        folder = context;
                        return const SizedBox();
                      },
                    ),
            ),
          ),
        ),
      );
      final storage = Completer<void>();
      final left = runForEach(
        folder,
        const ['notes.md', 'photo.jpg'],
        nameOf: (name) => name,
        done: 'deleted',
        work: (name) async {
          await storage.future;
          if (name == 'notes.md')
            throw const LocationsException('IO_ERROR', '');
        },
      );
      inFolder.value = false;
      await tester.pump();
      expect(folder.mounted, isFalse);
      storage.complete();
      expect(await left, ['notes.md']);
      await _settle(tester);

      expect(find.textContaining('1 of 2 deleted.'), findsOneWidget);
      expect(find.text('Not deleted: notes.md'), findsOneWidget);
      await _settle(tester, frames: 160);
    });

    testWidgets('nothing more is tried once the storage is not connected', (
      tester,
    ) async {
      final engine = _engine(
        _tree(),
        failing: {'notes.md': 'REPOSITORY_NOT_CONNECTED'},
      );
      await _pump(tester, engine: engine);
      await tester.tap(find.text('notes.md'));
      await _settle(tester);
      await _commandTap(tester, 'photo.jpg');
      await _press(tester, [_command, LogicalKeyboardKey.backspace]);
      await tester.tap(_button('Move to Trash'));
      await _settle(tester);

      expect(engine.callsTo('delete'), hasLength(1));
      expect(find.text('Not deleted: notes.md, photo.jpg'), findsOneWidget);
    });

    testWidgets('what a cut could not paste stays cut', (tester) async {
      final engine = _engine(
        _tree(),
        failing: {'notes.md': 'CAPABILITY_DENIED'},
      );
      final container = await _pump(
        tester,
        engine: engine,
        options: const FileViewOptions(layout: FilesLayout.columns),
      );
      await tester.tap(find.text('notes.md'));
      await _settle(tester);
      await _commandTap(tester, 'photo.jpg');
      await _press(tester, [_command, LogicalKeyboardKey.keyX]);
      await tester.tap(find.text('Documents'));
      await _settle(tester);
      await tester.tap(find.text('draft.md'));
      await _settle(tester);
      await _press(tester, [_command, LogicalKeyboardKey.keyV]);

      final left = container.read(filesClipboardControllerProvider);
      expect(left?.items.map((item) => item.entry.name), ['notes.md']);
      expect(left?.move, isTrue);
      expect(find.text('Not added to Transfers: notes.md'), findsOneWidget);
    });

    testWidgets('dragging a selected row takes the whole selection', (
      tester,
    ) async {
      await _pump(tester, engine: _engine(_tree()));
      await tester.tap(find.text('notes.md'));
      await _settle(tester);
      await _commandTap(tester, 'photo.jpg');
      final drag = tester
          .widgetList<Draggable<DraggedEntry>>(
            find.byType(Draggable<DraggedEntry>),
          )
          .map((row) => row.data!)
          .toList();
      final photo = drag.singleWhere((row) => row.entry.name == 'photo.jpg');
      expect(photo.all.map((row) => row.entry.name), ['photo.jpg', 'notes.md']);
      final summary = drag.singleWhere(
        (row) => row.entry.name == 'summary.pdf',
      );
      expect(summary.all, hasLength(1));
    });

    testWidgets('an item the filter hides is not deleted', (tester) async {
      final engine = _engine(_tree());
      await _pump(tester, engine: engine);
      await tester.tap(find.text('notes.md'));
      await _settle(tester);
      await _commandTap(tester, 'photo.jpg');
      await tester.enterText(find.byKey(filesFilterFieldKey), 'photo');
      await _settle(tester);
      await tester.tap(find.text('photo.jpg'));
      await _settle(tester);
      await _press(tester, [_command, LogicalKeyboardKey.keyA]);
      await tester.enterText(find.byKey(filesFilterFieldKey), 'notes');
      await _settle(tester);
      // The hidden photo is still selected, but Delete has nothing to act on.
      FocusManager.instance.primaryFocus?.unfocus();
      await _settle(tester);
      await _press(tester, [_command, LogicalKeyboardKey.backspace]);
      expect(find.textContaining('Trash?'), findsNothing);
      expect(engine.callsTo('delete'), isEmpty);
    });
  });

  group('sync pair rows', () {
    final pair = FolderPath([FolderRef(id: 'pair:p1/a', title: 'Photos')]);
    Map<String, List<Map<String, dynamic>>> tree() => {
      'pair:p1/a': [
        entryJson('one.jpg', parent: 'pair:p1/a'),
        entryJson('two.jpg', parent: 'pair:p1/a'),
      ],
    };

    testWidgets('no shortcut or drag changes one side of the pair', (
      tester,
    ) async {
      final engine = _engine(tree());
      final container = await _pump(tester, engine: engine, path: pair);
      await tester.tap(find.text('one.jpg'));
      await _settle(tester);
      await _press(tester, [_command, LogicalKeyboardKey.backspace]);
      await _press(tester, [LogicalKeyboardKey.enter]);
      await _press(tester, [LogicalKeyboardKey.space]);
      await _press(tester, [_command, LogicalKeyboardKey.keyX]);

      expect(container.read(filesClipboardControllerProvider), isNull);
      expect(find.byType(EditableText), findsOneWidget); // the filter field
      expect(find.text('Delete'), findsNothing);
      expect(find.byType(Draggable<DraggedEntry>), findsNothing);
      expect(engine.callsTo('delete'), isEmpty);
    });

    testWidgets('a long press on a phone starts no selection', (tester) async {
      await _pump(tester, engine: _engine(tree()), path: pair, desktop: false);
      await tester.longPress(find.text('one.jpg'));
      await _settle(tester);
      expect(find.textContaining('selected'), findsNothing);
      expect(find.byType(Checkbox), findsNothing);
    });

    testWidgets('an empty pair folder keeps its header', (tester) async {
      await _pump(tester, engine: _engine(const {}), path: pair);
      expect(find.text('This folder is empty'), findsOneWidget);
      expect(find.byType(PairPlaceHeader), findsOneWidget);
    });
  });

  group('time strip', () {
    final empty = FolderPath([
      FolderRef(id: 'snap:tok/a1b2', title: 'MacBook Pro'),
    ]);

    testWidgets('an empty version still leads to the others', (tester) async {
      FolderPath? shown;
      await _pump(
        tester,
        engine: _engine(const {}),
        path: empty,
        onReplace: (path) => shown = path,
        desktop: false,
      );
      expect(find.text('This folder is empty'), findsOneWidget);
      await tester.tap(find.byTooltip('Newer version'));
      expect(shown?.locationId, 'snap:tok/b2c3');
    });

    testWidgets('a drag opens one version, where it ends', (tester) async {
      final shown = <String>[];
      await _pump(
        tester,
        engine: _engine(const {}),
        path: empty,
        onReplace: (path) => shown.add(path.locationId),
      );
      final strip = tester.getRect(find.byType(BackupTimeStrip));
      final gesture = await tester.startGesture(
        Offset(strip.left + 48, strip.bottom - 20),
      );
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(Offset((strip.width - 96) / 10, 0));
        await tester.pump();
      }
      expect(shown, isEmpty);
      await gesture.up();
      await _settle(tester);
      expect(shown, ['snap:tok/c3d4']);
    });

    test('another version takes the place of the open one in Back', () {
      final container = ProviderContainer(
        overrides: [
          filesPreferencesStoreProvider.overrideWithValue(_MemoryStore()),
        ],
      );
      addTearDown(container.dispose);
      container.listen(filesWorkspaceControllerProvider, (_, _) {});
      final workspace = container.read(
        filesWorkspaceControllerProvider.notifier,
      );
      workspace
        ..open(empty)
        ..replace(FolderPath([FolderRef(id: 'snap:tok/b2c3', title: 'M')]))
        ..back();
      final pane = container
          .read(filesWorkspaceControllerProvider)
          .activeTab
          .pane;
      expect(pane.current.isThisDeviceRoot, isTrue);
      expect(pane.history, hasLength(2));
    });
  });

  group('large folders', () {
    Map<String, List<Map<String, dynamic>>> many() => {
      'local:home': [
        for (var i = 0; i < 5000; i++)
          entryJson('Folder ${'$i'.padLeft(4, '0')}', folder: true),
      ],
    };

    testWidgets('a phone builds only the rows on screen', (tester) async {
      await _pump(tester, engine: _engine(many()), desktop: false);
      expect(find.text('Folder 0000'), findsOneWidget);
      expect(find.byType(ToneListRow).evaluate().length, lessThan(40));
    });

    testWidgets('the destination list builds only the rows on screen', (
      tester,
    ) async {
      final engine = _engine(many());
      await _pump(tester, engine: engine);
      final context = tester.element(find.byType(FolderEntriesView));
      pickDestinationFolder(context, title: 'Copy to').ignore();
      await _settle(tester);
      final places = find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(ToneListRow),
      );
      expect(places.evaluate().length, lessThan(40));
    });
  });

  group('rules', () {
    test('a Shift range grows and shrinks from its end', () {
      const ids = ['a', 'b', 'c', 'd'];
      var selection = const FileSelection().toggle('b');
      selection = selection.extendTo('c', ids).extendTo('d', ids);
      expect(selection.ids, {'b', 'c', 'd'});
      expect(selection.cursor, 'd');
      selection = selection.extendTo('c', ids);
      expect(selection.ids, {'b', 'c'});
      selection = selection.extendTo('a', ids);
      expect(selection.ids, {'a', 'b'});
    });

    testWidgets('Shift and the arrow keys select more than two rows', (
      tester,
    ) async {
      await _pump(tester, engine: _engine(_tree()));
      await tester.tap(find.text('Documents'));
      await _settle(tester);
      for (var i = 0; i < 3; i++) {
        await _press(tester, [
          LogicalKeyboardKey.shiftLeft,
          LogicalKeyboardKey.arrowDown,
        ]);
      }
      await _press(tester, [_command, LogicalKeyboardKey.backspace]);
      expect(find.textContaining('4 items'), findsOneWidget);
    });

    test('Back remembers the last 50 folders', () {
      var pane = FilesPane.at(_home);
      for (var i = 0; i < 80; i++) {
        pane = pane.visit(
          FolderPath([FolderRef(id: 'local:home/$i', title: '$i')]),
        );
      }
      expect(pane.history, hasLength(FilesPane.historyLimit));
      expect(pane.current.locationId, 'local:home/79');
      expect(pane.back().current.locationId, 'local:home/78');
    });

    test('two changes made before the first load are both kept', () async {
      final container = ProviderContainer(
        overrides: [
          filesPreferencesStoreProvider.overrideWithValue(_MemoryStore()),
        ],
      );
      addTearDown(container.dispose);
      final prefs = container.read(filesPreferencesProvider.notifier);
      await Future.wait([
        prefs.setFolderName('local:a', 'A'),
        prefs.setFolderName('local:b', 'B'),
      ]);
      expect(container.read(filesPreferencesProvider).value?.folderNames, {
        'local:a': 'A',
        'local:b': 'B',
      });
    });
  });

  testWidgets('a tile that gets another file asks for its picture', (
    tester,
  ) async {
    final engine = FakeEngine({
      'localCopy': (payload) => okEnvelope({
        'path': '/tmp/${(jsonDecode(payload)['id'] as String).split('/').last}',
        'size': 1,
      }),
    });
    Future<void> show(Map<String, dynamic> entry) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            locationsServiceProvider.overrideWithValue(
              LocationsService(engine.invoke),
            ),
          ],
          child: MaterialApp(
            home: FileThumbnail(entry: FileEntry.fromJson(entry), iconSize: 28),
          ),
        ),
      );
      await _settle(tester);
    }

    await show(entryJson('a.jpg', size: 10));
    await show(entryJson('b.jpg', size: 10));
    await show(entryJson('b.jpg', size: 12));
    expect(_sent(engine, 'localCopy', 'id'), [
      'local:home/a.jpg',
      'local:home/b.jpg',
      'local:home/b.jpg',
    ]);
  });

  testWidgets('a menu that cannot load says why', (tester) async {
    final engine = _engine(
      _tree(),
      more: {'resolve': (_) => failEnvelope('UNKNOWN_LOCATION')},
    );
    await _pump(tester, engine: engine);
    await tester.tap(find.byTooltip('More').first);
    await _settle(tester);
    expect(
      find.text("This place isn't set up on this device any more."),
      findsOneWidget,
    );
  });
}
