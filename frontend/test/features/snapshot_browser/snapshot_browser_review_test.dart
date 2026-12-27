import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show SemanticsAction;

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/files/application/backup_places.dart';
import 'package:syncter/src/features/files/data/backup_versions_service.dart';
import 'package:syncter/src/features/snapshot_browser/presentation/snapshot_browser_screen.dart';

class _FakeConfigService implements RepositoryConfigService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Map<String, dynamic> _entry(
  String name, {
  String type = 'file',
  int size = 2800000,
}) => {
  'name': name,
  'type': type,
  'size': type == 'dir' ? 0 : size,
  'mtime': '2026-12-11T09:41:00Z',
  '_parent_tree_id': 'tree-1',
};

Map<String, List<Map<String, dynamic>>> _dirs() => {
  '/': [_entry('Photos', type: 'dir')],
  '/Photos': [
    _entry('2026', type: 'dir'),
    _entry('Projects', type: 'dir'),
    _entry('Taxes 2025.pdf', size: 842000),
  ],
  '/Photos/2026': [
    _entry('Raw', type: 'dir'),
    _entry('IMG_2041.HEIC', size: 3200000),
    _entry('Receipt 2026.pdf', size: 640000),
  ],
  '/Photos/2026/Raw': [
    _entry('IMG_2036.HEIC', size: 3100000),
    _entry('Burst', type: 'dir'),
  ],
};

class _FakeFfi implements FFIRepository {
  // No backup is in a workspace here; the copy-out approval check reads this.
  @override
  Future<List<Map<String, dynamic>>> listBackupSettings() async => const [];

  _FakeFfi({
    Map<String, List<Map<String, dynamic>>>? dirs,
    this.failExtract = false,
  }) : dirs = dirs ?? _dirs();

  final Map<String, List<Map<String, dynamic>>> dirs;
  final bool failExtract;
  int extractCalls = 0;
  int cancelCalls = 0;
  Completer<String>? extractCompleter;
  Completer<Map<String, dynamic>>? selectionCompleter;

  @override
  bool isConnectedTo(String remote, String path) => true;

  @override
  Future<void> prepareRepository(String password) async {}

  @override
  Future<DirectoryEntriesResult> listDir(
    String snapshotID,
    String browseDir,
    String password,
  ) async => DirectoryEntriesResult(
    treeId: 'tree:$browseDir',
    entries: dirs[browseDir] ?? const [],
  );

  @override
  Future<String> extractFileWithProgress({
    required String snapshotId,
    required String filePath,
    required String backupId,
    String? parentTreeId,
  }) async {
    extractCalls++;
    final pending = extractCompleter;
    if (pending != null) return pending.future;
    if (failExtract) throw Exception('offline');
    return '/tmp/not-there.jpg';
  }

  @override
  Future<Map<String, dynamic>> getExtractProgress() async => {
    'active': extractCompleter != null && !extractCompleter!.isCompleted,
    'files_finished': 1,
    'files_total': 3,
    'bytes_written': 1200,
    'bytes_total': 2800,
    'current_path': '/photo.jpg',
  };

  @override
  Future<Map<String, dynamic>> extractSelection({
    required String snapshotId,
    required List<String> paths,
    required String backupId,
    String? destPath,
  }) {
    final pending = selectionCompleter;
    if (pending != null) return pending.future;
    return Future.error(Exception('offline'));
  }

  @override
  Future<bool> cancelOperation(String kind) async {
    cancelCalls++;
    final extract = extractCompleter;
    if (extract != null && !extract.isCompleted) {
      extract.completeError(Exception('cancelled'));
    }
    final selection = selectionCompleter;
    if (selection != null && !selection.isCompleted) {
      selection.completeError(Exception('cancelled'));
    }
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _repository = RepositoryConfig(
  id: 'local-backup',
  name: 'Photos',
  path: '/Users/maa/Backups',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<AppDatabase> pumpBrowser(
    WidgetTester tester, {
    required _FakeFfi ffi,
    Size size = const Size(800, 600),
    double textScale = 1.0,
    bool addToRoot = false,
    BackupVersionsService? versions,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });
    final database = AppDatabase.test(NativeDatabase.memory());
    addTearDown(database.close);
    final screen = SnapshotBrowserScreen(
      snapshotID: 'snap-1',
      snapshotLabel: 'Fri, Dec 11, 6:12 PM',
      repository: _repository,
      consumerMode: true,
      headerSubtitle: 'Photos · Latest version',
      changeVersionLabel: 'Change version or backup',
      onChangeVersion: () {},
    );
    final Widget home = addToRoot
        ? Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => Navigator.of(context)
                      .push(MaterialPageRoute<void>(builder: (_) => screen)),
                  child: const Text('Open browser'),
                ),
              ),
            ),
          )
        : screen;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          ffiRepositoryProvider.overrideWithValue(ffi),
          if (versions != null)
            backupVersionsServiceProvider.overrideWithValue(versions),
          repositoryConfigServiceProvider.overrideWithValue(
            _FakeConfigService(),
          ),
        ],
        child: MaterialApp(home: home),
      ),
    );
    if (addToRoot) {
      await tester.tap(find.text('Open browser'));
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
    }
    return database;
  }

  Future<void> open2026(WidgetTester tester) async {
    await tester.tap(find.text('2026'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
  }

  testWidgets('desktop Columns shows three folder columns and details pane', (
    tester,
  ) async {
    await pumpBrowser(tester, ffi: _FakeFfi(), size: const Size(1440, 900));
    await open2026(tester);

    await tester.tap(find.text('Columns'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('DETAILS'), findsOneWidget);
    expect(find.text('PHOTOS'), findsOneWidget);
    expect(find.text('2026'), findsWidgets);
    expect(find.text('RAW'), findsOneWidget);
    expect(find.text('/Photos/2026/Raw/IMG_2036.HEIC'), findsOneWidget);
    expect(find.text('RECOVER FILE'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  Future<void> chooseColumns(WidgetTester tester) async {
    await tester.tap(find.byTooltip('View, sort and filter'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Columns'));
    await tester.pump();
    await tester.ensureVisible(find.text('APPLY'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('APPLY'));
    await tester.pumpAndSettle();
  }

  Finder tab(String name) => find.widgetWithText(Tab, name);

  testWidgets('phone Columns shows the folders beside the open one as tabs', (
    tester,
  ) async {
    await pumpBrowser(tester, ffi: _FakeFfi(), size: const Size(390, 844));
    await chooseColumns(tester);
    expect(find.byType(Tab), findsNothing, reason: 'nothing is beside it');

    await open2026(tester);
    await tester.pumpAndSettle();
    expect(tab('2026'), findsOneWidget);
    expect(tab('Projects'), findsOneWidget);
    expect(find.text('Taxes 2025.pdf'), findsNothing);
    // The list keeps the whole page.
    expect(tester.getSize(find.byType(ListView)).width, 390 - 2 * 24);

    await tester.tap(tab('Projects'));
    await tester.pumpAndSettle();
    expect(find.text('This folder is empty'), findsOneWidget);
    expect(tab('2026'), findsOneWidget, reason: 'the tabs stay');

    await tester.fling(
      find.text('This folder is empty'),
      const Offset(200, 0),
      900,
    );
    await tester.pumpAndSettle();
    expect(find.text('IMG_2041.HEIC'), findsOneWidget);

    await tester.tap(find.text('Raw'));
    await tester.pumpAndSettle();
    expect(find.text('IMG_2036.HEIC'), findsOneWidget);
    expect(find.byType(Tab), findsNothing, reason: 'Raw is the only folder');

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('IMG_2041.HEIC'), findsOneWidget);
    expect(tab('Projects'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone Columns shows a file before it downloads it', (
    tester,
  ) async {
    final ffi = _FakeFfi(failExtract: true);
    final asked = <String>[];
    await pumpBrowser(
      tester,
      ffi: ffi,
      size: const Size(390, 844),
      versions: BackupVersionsService((method, payload) async {
        final id = (jsonDecode(payload) as Map)['id'] as String?;
        if (id != null) asked.add(id);
        return {
          'success': true,
          'data': {'token': 'tok', 'exists': false},
        };
      }),
    );
    await chooseColumns(tester);
    await open2026(tester);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Receipt 2026.pdf'));
    await tester.pumpAndSettle();
    expect(find.text('OPEN'), findsOneWidget);
    expect(find.text('SHARE'), findsOneWidget);
    expect(ffi.extractCalls, 0);

    await tester.tap(find.text('RECOVER'));
    await tester.pumpAndSettle();
    expect(asked, ['snap:tok/snap-1/Photos/2026/Receipt%202026.pdf']);
    expect(find.text('Restore “Receipt 2026.pdf”'), findsOneWidget);
    await tester.tapAt(const Offset(195, 20));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Receipt 2026.pdf'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OPEN'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(ffi.extractCalls, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Columns opens files in a window without the details pane', (
    tester,
  ) async {
    final ffi = _FakeFfi(failExtract: true);
    await pumpBrowser(tester, ffi: ffi, size: const Size(1000, 800));
    await open2026(tester);
    await chooseColumns(tester);
    expect(tab('Projects'), findsOneWidget);

    await tester.tap(find.text('IMG_2041.HEIC'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(ffi.extractCalls, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed open shows a Retry toast that retries the extract', (
    tester,
  ) async {
    final ffi = _FakeFfi(failExtract: true);
    await pumpBrowser(tester, ffi: ffi);
    await open2026(tester);

    await tester.tap(find.text('IMG_2041.HEIC'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));

    expect(ffi.extractCalls, 1);
    expect(
      find.text(
        'Could not download that file. Check the connection and try again.',
      ),
      findsOneWidget,
    );
    expect(find.text('RETRY'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);

    await tester.tap(find.text('RETRY'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
    expect(ffi.extractCalls, 2);
  });

  testWidgets('full-screen image viewer closes with Escape and system back', (
    tester,
  ) async {
    final path = await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('syncter-rev-d-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/IMG_2041.HEIC');
      await file.writeAsBytes(const [
        0x89,
        0x50,
        0x4E,
        0x47,
        0x0D,
        0x0A,
        0x1A,
        0x0A,
        0x00,
        0x00,
        0x00,
        0x0D,
        0x49,
        0x48,
        0x44,
        0x52,
        0x00,
        0x00,
        0x00,
        0x01,
        0x00,
        0x00,
        0x00,
        0x01,
        0x08,
        0x06,
        0x00,
        0x00,
        0x00,
        0x1F,
        0x15,
        0xC4,
        0x89,
        0x00,
        0x00,
        0x00,
        0x0A,
        0x49,
        0x44,
        0x41,
        0x54,
        0x78,
        0x9C,
        0x63,
        0x00,
        0x00,
        0x00,
        0x02,
        0x00,
        0x01,
        0xE2,
        0x21,
        0xBC,
        0x33,
        0x00,
        0x00,
        0x00,
        0x00,
        0x49,
        0x45,
        0x4E,
        0x44,
        0xAE,
        0x42,
        0x60,
        0x82,
      ]);
      return file.path;
    });
    final ffi = _FakeFfi();
    ffi.extractCompleter = Completer<String>()..complete(path!);
    await pumpBrowser(tester, ffi: ffi);
    await open2026(tester);

    await tester.tap(find.text('IMG_2041.HEIC'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Close'), findsOneWidget);
    expect(find.byTooltip('Share'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Close'), findsNothing);

    await tester.tap(find.text('IMG_2041.HEIC'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Close'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byTooltip('Close'), findsNothing);
  });

  testWidgets('tile and view switcher expose button semantics', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpBrowser(tester, ffi: _FakeFfi(), size: const Size(1440, 900));
    await open2026(tester);

    final row = tester.getSemantics(
      find.bySemanticsLabel(RegExp('IMG_2041.HEIC')).first,
    );
    expect(row.label, contains('IMG_2041.HEIC'));
    expect(row.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);

    final list = tester.getSemantics(find.bySemanticsLabel('List'));
    expect(list.label, contains('List'));
    expect(list.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);

    await tester.tap(find.byTooltip('More actions for IMG_2041.HEIC'));
    await tester.pumpAndSettle();
    final open = tester.getSemantics(find.bySemanticsLabel('Open'));
    expect(open.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    semantics.dispose();
  });

  testWidgets('phone sheets on a nested navigator return the chosen layout', (
    tester,
  ) async {
    await pumpBrowser(
      tester,
      ffi: _FakeFfi(),
      size: const Size(390, 844),
      addToRoot: true,
    );
    await open2026(tester);

    await tester.tap(find.byTooltip('View, sort and filter'));
    await tester.pumpAndSettle();
    expect(find.text('View & sort'), findsOneWidget);
    await tester.tap(find.text('Gallery'));
    await tester.pump();
    await tester.ensureVisible(find.text('APPLY'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('APPLY'));
    await tester.pumpAndSettle();

    expect(find.text('View & sort'), findsNothing);
    // Gallery view on a phone is a single column of tall cards.
    expect(find.text('IMG_2041.HEIC'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('320px at 1.3x text scale does not overflow any view', (
    tester,
  ) async {
    await pumpBrowser(
      tester,
      ffi: _FakeFfi(),
      size: const Size(320, 700),
      textScale: 1.3,
    );
    expect(tester.takeException(), isNull);
    await open2026(tester);
    expect(tester.takeException(), isNull);

    for (final layout in ['Mosaic', 'Gallery', 'List', 'Columns']) {
      await tester.tap(find.byTooltip('View, sort and filter'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(layout));
      await tester.tap(find.text(layout));
      await tester.pump();
      await tester.ensureVisible(find.text('APPLY'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('APPLY'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: layout);
    }

    await tester.longPress(find.text('IMG_2041.HEIC'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Select all'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('Files tab root keeps the desktop list without a details pane', (
    tester,
  ) async {
    await pumpBrowser(tester, ffi: _FakeFfi(), size: const Size(1440, 900));
    expect(find.text('2026'), findsOneWidget);
    expect(find.text('DETAILS'), findsNothing);
    expect(find.text('Mosaic'), findsNothing);
  });

  testWidgets('mosaic card shows progress and Cancel cancels the extract', (
    tester,
  ) async {
    final ffi = _FakeFfi();
    ffi.extractCompleter = Completer<String>();
    await pumpBrowser(tester, ffi: ffi, size: const Size(390, 844));
    await open2026(tester);

    await tester.tap(find.byTooltip('View, sort and filter'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mosaic'));
    await tester.pump();
    await tester.ensureVisible(find.text('APPLY'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('APPLY'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('IMG_2041.HEIC'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(find.text('Cancel'), findsOneWidget);
    // A single-file download has no journal entry to resume from, so it
    // offers Cancel only, never Pause or Resume.
    expect(find.text('Pause'), findsNothing);
    expect(find.text('Resume'), findsNothing);
    expect(find.textContaining('complete'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(ffi.cancelCalls, 1);
    await tester.pump(const Duration(seconds: 7));
  });

  testWidgets('selection bar shows progress and its Cancel works', (
    tester,
  ) async {
    final ffi = _FakeFfi();
    ffi.selectionCompleter = Completer<Map<String, dynamic>>();
    await pumpBrowser(tester, ffi: ffi, size: const Size(390, 844));
    await open2026(tester);

    await tester.longPress(find.text('IMG_2041.HEIC'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('DOWNLOAD'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(find.text('Cancel'), findsNWidgets(2));
    expect(find.textContaining('complete'), findsOneWidget);

    await tester.tap(find.text('Cancel').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(ffi.cancelCalls, 1);
    await tester.pump(const Duration(seconds: 7));
  });
}
