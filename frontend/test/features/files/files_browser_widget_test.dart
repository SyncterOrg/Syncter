import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/features/files/application/files_providers.dart';
import 'package:syncter/src/features/files/application/place_sections.dart';
import 'package:syncter/src/features/files/data/files_preferences_store.dart';
import 'package:syncter/src/features/files/data/locations_service.dart';
import 'package:syncter/src/features/files/domain/folder_path.dart';
import 'package:syncter/src/features/files/domain/places.dart';
import 'package:syncter/src/features/files/presentation/desktop_files_view.dart';
import 'package:syncter/src/features/files/presentation/folder_entries_view.dart';
import 'package:syncter/src/features/files/presentation/files_browser_screen.dart';
import 'package:syncter/src/features/files/presentation/files_widgets.dart';
import 'package:syncter/src/features/files/presentation/phone_files_view.dart';

import 'files_test_support.dart';

class _EmptyStore implements FilesPreferencesStore {
  @override
  Future<String?> read() async => null;

  @override
  Future<void> write(String json) async {}
}

final _home = FolderPath([FolderRef(id: 'local:home/', title: 'Home')]);
final _work = FolderPath([FolderRef(id: 'conn:abc/', title: 'Work S3')]);

List<PlaceSection> _sections({bool withConnection = true}) => groupPlaces({
  PlaceGroup.thisDevice: [
    PlaceItem(key: 'home', title: 'Home', target: FolderTarget(_home)),
    PlaceItem(
      key: 'docs',
      title: 'Documents',
      target: FolderTarget(
        FolderPath([FolderRef(id: 'local:documents/', title: 'Documents')]),
      ),
    ),
  ],
  PlaceGroup.connections: [
    if (withConnection)
      PlaceItem(key: 'work', title: 'Work S3', target: FolderTarget(_work)),
  ],
  PlaceGroup.backups: const [
    PlaceItem(key: 'mbp', title: 'MacBook Pro', target: UnbrowsableTarget()),
  ],
  PlaceGroup.syncPairs: const [
    PlaceItem(
      key: 'pair',
      title: 'Docs · Google Drive',
      target: UnbrowsableTarget(),
    ),
  ],
});

/// One listing batch per folder: home has a file and a folder.
LocationsService _locations() => LocationsService((method, payload) async {
  if (method == 'listStart') {
    return okEnvelope({
      'listing_id': 'l0123456789abcdef',
      'listed_at': '2026-12-19T00:00:00Z',
      'cached': false,
    });
  }
  if (method == 'listNext') {
    return okEnvelope({
      'items': [
        entryJson(
          'Documents',
          folder: true,
          modified: DateTime.now().toUtc().toIso8601String(),
        ),
        entryJson(
          'notes.md',
          size: 2100 * 1000,
          modified: '2026-12-18T09:00:00Z',
        ),
      ],
      'done': true,
    });
  }
  return okEnvelope();
});

Future<void> _pump(
  WidgetTester tester,
  Widget home, {
  required Size size,
  LocationsService? locations,
  List<Override> overrides = const [],
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        filesPreferencesStoreProvider.overrideWithValue(_EmptyStore()),
        locationsServiceProvider.overrideWithValue(locations ?? _locations()),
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
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  testWidgets('a folder without its storage says that only kept items show', (
    tester,
  ) async {
    await _pump(
      tester,
      Scaffold(
        body: FolderEntriesView(
          path: FolderPath([FolderRef(id: 'conn:abc/', title: 'Work S3')]),
          desktop: false,
          onOpenFolder: (_) {},
          onReplaceFolder: (_) {},
        ),
      ),
      size: const Size(320, 700),
      locations: LocationsService((method, payload) async {
        if (method == 'listStart') {
          return okEnvelope({'listing_id': 'l1', 'cached': false});
        }
        if (method == 'listNext') {
          return okEnvelope({
            'items': [entryJson('kept.pdf', parent: 'conn:abc/')],
            'done': true,
            'offline': true,
          });
        }
        return okEnvelope();
      }),
    );
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text("Couldn't reach this place"), findsOneWidget);
    expect(
      find.text('Only items kept on this device are shown.'),
      findsOneWidget,
    );
    expect(find.text('kept.pdf'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone places list shows only the groups that exist', (
    tester,
  ) async {
    await _pump(
      tester,
      const FilesBrowserScreen(),
      size: const Size(390, 844),
      overrides: [
        placeSectionsProvider.overrideWith((ref) async => _sections()),
      ],
    );

    expect(find.text('Files'), findsOneWidget);
    expect(find.text('THIS DEVICE'), findsOneWidget);
    expect(find.text('CONNECTIONS'), findsOneWidget);
    expect(find.text('BACKUPS'), findsOneWidget);
    expect(find.text('SYNC PAIRS'), findsOneWidget);
    expect(find.text('FAVOURITES'), findsNothing);
    expect(find.text('RECENT'), findsNothing);
    expect(find.text('Work S3'), findsOneWidget);
    expect(find.text('Docs · Google Drive'), findsOneWidget);
  });

  testWidgets('phone first run with no places shows the empty state', (
    tester,
  ) async {
    await _pump(
      tester,
      const PhoneFilesView(),
      size: const Size(390, 844),
      overrides: [placeSectionsProvider.overrideWith((ref) async => const [])],
    );

    expect(find.text('No places yet'), findsNothing);
    expect(find.text('Add a folder'), findsOneWidget);
    expect(find.text('Add a connection'), findsOneWidget);
  });

  testWidgets('phone folder page shows the back title, subtitle and rows', (
    tester,
  ) async {
    final path = FolderPath([
      FolderRef(id: 'conn:abc/', title: 'Work S3'),
      FolderRef(id: 'conn:abc/projects', title: 'projects'),
      FolderRef(id: 'conn:abc/projects/2026', title: '2026'),
    ]);
    await _pump(
      tester,
      PhoneFolderScreen(path: path),
      size: const Size(390, 844),
    );

    expect(find.text('2026'), findsOneWidget);
    expect(find.text('Work S3 · projects'), findsOneWidget);
    expect(find.text('Documents'), findsOneWidget);
    expect(find.text('Folder · Today'), findsOneWidget);
    expect(find.text('notes.md'), findsOneWidget);
    expect(find.text('2.1 MB · Online only'), findsOneWidget);
  });

  testWidgets('desktop first run opens This device with its sidebar', (
    tester,
  ) async {
    await _pump(
      tester,
      const DesktopFilesView(),
      size: const Size(1440, 900),
      overrides: [
        placeSectionsProvider.overrideWith((ref) async => _sections()),
      ],
    );

    expect(find.text('This device'), findsWidgets);
    expect(
      find.text(
        "Folders you pick on this device. Other devices don't see them.",
      ),
      findsOneWidget,
    );
    expect(find.text('CONNECTIONS'), findsOneWidget);
    expect(find.text('Work S3'), findsOneWidget);
    expect(find.text('Home'), findsWidgets);
  });

  testWidgets('desktop opens a place, then Alt+Left goes back', (tester) async {
    await _pump(
      tester,
      const DesktopFilesView(),
      size: const Size(1440, 900),
      overrides: [
        placeSectionsProvider.overrideWith((ref) async => _sections()),
      ],
    );

    await tester.tap(find.text('Home').first);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('notes.md'), findsOneWidget);
    expect(find.text('NAME'), findsOneWidget);
    expect(find.text('2.1 MB'), findsOneWidget);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('notes.md'), findsNothing);
    expect(
      find.text(
        "Folders you pick on this device. Other devices don't see them.",
      ),
      findsOneWidget,
    );
  });

  testWidgets('split view shows two panes and turns off again', (tester) async {
    await _pump(
      tester,
      const DesktopFilesView(),
      size: const Size(1440, 900),
      overrides: [
        placeSectionsProvider.overrideWith((ref) async => _sections()),
      ],
    );

    await tester.tap(find.byTooltip('Split view'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byTooltip('Close split view'), findsOneWidget);
    expect(find.byType(VerticalDivider), findsNWidgets(2));

    await tester.tap(find.byTooltip('Close split view'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byTooltip('Split view'), findsOneWidget);
  });

  testWidgets('web fallback names the place and the app', (tester) async {
    await _pump(
      tester,
      const Scaffold(body: FilesWebFallback(name: 'Home NAS')),
      size: const Size(1440, 900),
    );

    expect(find.text('Open in the desktop or mobile app'), findsOneWidget);
    expect(
      find.text('Browsing Home NAS needs the Syncter desktop or mobile app.'),
      findsOneWidget,
    );
  });
}
