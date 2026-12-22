import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:riverpod/misc.dart' show Override;
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/ffi/selected_repository_session.dart';
import 'package:syncter/src/core/ffi/transfer_journal.dart';
import 'package:syncter/src/core/notifications/root_navigator_key.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/theme/app_tokens.dart';
import 'package:syncter/src/core/widgets/tone/tone_icon.dart';
import 'package:syncter/src/core/widgets/tone/tone_sheet.dart';
import 'package:syncter/src/core/widgets/tone/tone_toast.dart';
import 'package:syncter/src/features/activity/application/inline_jobs.dart';
import 'package:syncter/src/features/activity/application/pending_transfer_store.dart';
import 'package:syncter/src/features/dashboard/application/snapshot_version_controller.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/snapshot_browser/presentation/snapshot_browser_screen.dart';

class _MemoryStore implements PendingTransferStore {
  final List<TransferRequest> entries = [];

  @override
  Future<List<TransferRequest>> load() async => [...entries];

  @override
  Future<void> put(TransferRequest request) async {
    entries
      ..removeWhere((entry) => entry.id == request.id)
      ..add(request);
  }

  @override
  Future<void> remove(String id) async {
    entries.removeWhere((entry) => entry.id == id);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeConfigService implements RepositoryConfigService {

  _FakeConfigService(this.repository);

  final RepositoryConfig repository;

  @override
  Future<List<RepositoryConfig>> getRepositories() async => [repository];

  @override
  Future<RepositoryConfig?> getSelectedRepository() async => repository;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeFacade implements SelectedRepositorySessionFacade {
  _FakeFacade(this.ffi);

  final FFIRepository ffi;

  @override
  Future<ConnectedSelectedRepository> connectRepository(
    RepositoryConfig repository, {
    String? serializedRemoteConfig,
  }) async => ConnectedSelectedRepository(
    repository: repository,
    ffiRepository: ffi,
    effectiveRemote: '',
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Map<String, dynamic> _entry(
  String name, {
  String type = 'file',
  int size = 3200000,
  String mtime = '2026-12-11T12:00:00Z',
}) => {
  'name': name,
  'type': type,
  'size': type == 'dir' ? 0 : size,
  'mtime': mtime,
  '_parent_tree_id': 'tree-1',
};

Map<String, List<Map<String, dynamic>>> _dirs() => {
  '/': [_entry('Photos', type: 'dir')],
  '/Photos': [
    _entry('2026', type: 'dir'),
    _entry('Raw', type: 'dir'),
    _entry('IMG_2041.HEIC', size: 3200000),
    _entry('Taxes 2025.pdf', size: 842000),
  ],
};

class _FakeFfi implements FFIRepository {
  // No backup is in a workspace here; the copy-out approval check reads this.
  @override
  Future<List<Map<String, dynamic>>> listBackupSettings() async => const [];

  _FakeFfi({
    Map<String, List<Map<String, dynamic>>>? dirs,
    this.listError,
    this.extractPath,
  }) : dirs = dirs ?? _dirs();

  final Map<String, List<Map<String, dynamic>>> dirs;
  final Object? listError;
  final String? extractPath;
  int selectionCalls = 0;
  List<String> lastSelectionPaths = const [];
  bool succeedSelection = false;
  Map<String, dynamic> selectionResult = const {
    'success': true,
    'local_path': '',
  };
  Object? selectionError;
  Completer<Map<String, dynamic>>? selectionCompleter;
  TransferRequest? journalEntry;

  @override
  bool isConnectedTo(String remote, String path) => true;

  @override
  Future<void> prepareRepository(String password) async {}

  @override
  Future<DirectoryEntriesResult> listDir(
    String snapshotID,
    String browseDir,
    String password,
  ) async {
    if (listError != null) throw listError!;
    return DirectoryEntriesResult(
      treeId: 'tree:$browseDir',
      entries: dirs[browseDir] ?? const [],
    );
  }

  @override
  Future<String> extractFileWithProgress({
    required String snapshotId,
    required String filePath,
    required String backupId,
    String? parentTreeId,
  }) async => extractPath ?? '/tmp/not-there.jpg';

  @override
  Future<Map<String, dynamic>> getExtractProgress() async => {
    'active': selectionCompleter != null && !selectionCompleter!.isCompleted,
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
  }) async {
    selectionCalls++;
    lastSelectionPaths = [...paths];
    if (selectionError != null) throw selectionError!;
    if (succeedSelection) {
      return selectionResult;
    }
    final entry = TransferJournal.begin(
      kind: TransferKinds.extractSelection,
      remote: '',
      path: _repository.path,
      snapshotId: snapshotId,
      paths: paths,
      destPath: destPath ?? '',
    );
    journalEntry = entry;
    try {
      return await selectionCompleter!.future;
    } finally {
      TransferJournal.remove(entry.id);
    }
  }

  @override
  Future<bool> cancelOperation(String kind) async {
    final selection = selectionCompleter;
    if (selection != null && !selection.isCompleted) {
      selection.completeError(Exception('cancelled'));
      return true;
    }
    return false;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _repository = RepositoryConfig(
  id: 'local-backup',
  name: 'Photos',
  path: '/Users/maa/Backups',
);

const _driveRepository = RepositoryConfig(
  id: 'local-backup',
  name: 'Photos',
  path: '/Users/maa/Backups',
  rcloneConfig: '{"type":"drive"}',
);

ThemeData _theme() => AppThemeBuilder.build(
  preset: AppThemeCatalog.presets.first,
  brightness: Brightness.dark,
);

Future<void> _waitFor(
  WidgetTester tester,
  bool Function() condition, {
  int tries = 300,
}) async {
  for (var i = 0; i < tries && !condition(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  expect(condition(), isTrue);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<ProviderContainer> pumpBrowser(
    WidgetTester tester, {
    required _FakeFfi ffi,
    RepositoryConfig repository = _repository,
    Size size = const Size(390, 844),
    bool isWeb = false,
    _MemoryStore? store,
    List<Override> overrides = const [],
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    final database = AppDatabase.test(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        ffiRepositoryProvider.overrideWithValue(ffi),
        repositoryConfigServiceProvider.overrideWithValue(
          _FakeConfigService(repository),
        ),
        selectedRepositorySessionFacadeProvider.overrideWithValue(
          _FakeFacade(ffi),
        ),
        pendingTransferStoreProvider.overrideWithValue(store ?? _MemoryStore()),
        ...overrides,
      ],
    );
    addTearDown(() async {
      container.dispose();
      await database.close();
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: _theme(),
          navigatorKey: rootNavigatorKey,
          home: ToneToastScope(
            tabBar: false,
            pillVisible: false,
            child: KeyedSubtree(
              key: rootToastAnchorKey,
              child: SnapshotBrowserScreen(
                snapshotID: 'snap-1',
                snapshotLabel: 'Fri, Dec 11, 6:12 PM',
                repository: repository,
                consumerMode: true,
                headerSubtitle: 'Photos · Latest version',
                changeVersionLabel: 'Change version or backup',
                onChangeVersion: () {},
                isWeb: isWeb,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
    return container;
  }

  testWidgets('details sheet date includes the year', (tester) async {
    await pumpBrowser(tester, ffi: _FakeFfi());
    await tester.tap(find.byTooltip('More actions for IMG_2041.HEIC'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Details'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Dec 11, 2026'), findsOneWidget);
    expect(find.textContaining('/Photos/IMG_2041.HEIC'), findsOneWidget);
    expect(find.text('CLOSE'), findsOneWidget);
    await tester.tap(find.text('CLOSE'));
    await tester.pumpAndSettle();
  });

  testWidgets('viewer caption includes the year on phone', (tester) async {
    final path = await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('syncter-d34-');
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
    await pumpBrowser(tester, ffi: _FakeFfi(extractPath: path));
    await tester.tap(find.text('IMG_2041.HEIC'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Dec 11, 2026'), findsOneWidget);
  });

  testWidgets('expired auth shows banner and reconnect sheet', (
    tester,
  ) async {
    final ffi = _FakeFfi(
      listError: const FfiException('expired', code: 'REMOTE_AUTH_EXPIRED'),
    );
    await pumpBrowser(tester, ffi: ffi, repository: _driveRepository);
    await _waitFor(
      tester,
      () => find.text('Reconnect Cloud Account').evaluate().isNotEmpty,
    );
    expect(
      find.text(
        'Cloud access for this backup has expired. Reconnect the account to '
        'keep browsing this version without leaving the current screen.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('RECONNECT'));
    await tester.pumpAndSettle();
    expect(find.byKey(toneSheetKey), findsOneWidget);
    expect(find.text('RECONNECT GOOGLE DRIVE'), findsOneWidget);
    expect(find.text('NOT NOW'), findsOneWidget);
    await tester.tap(find.text('NOT NOW'));
    await tester.pumpAndSettle();
    expect(find.byKey(toneSheetKey), findsNothing);
  });

  testWidgets('web menu keeps Share and shows the warning toast', (
    tester,
  ) async {
    await pumpBrowser(tester, ffi: _FakeFfi(), isWeb: true);
    await tester.tap(find.byTooltip('More actions for IMG_2041.HEIC'));
    await tester.pumpAndSettle();
    expect(find.text('Share'), findsOneWidget);
    expect(find.text('Share folder'), findsNothing);
    await tester.tap(find.text('Share'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(
      find.text('Sharing works in the desktop and mobile apps.'),
      findsOneWidget,
    );
    expect(
      find.byWidgetPredicate(
        (widget) => widget is ToneTile && widget.icon == 'share-2',
      ),
      findsOneWidget,
    );

    await tester.tap(find.byTooltip('More actions for Raw'));
    await tester.pumpAndSettle();
    expect(find.text('Share folder'), findsOneWidget);
    await tester.tap(find.text('Share folder'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(
      find.text('Sharing works in the desktop and mobile apps.'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('paused download shows Resume and Cancel inline', (
    tester,
  ) async {
    final ffi = _FakeFfi()..selectionCompleter = Completer();
    final container = await pumpBrowser(tester, ffi: ffi);
    await tester.longPress(find.text('IMG_2041.HEIC'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('DOWNLOAD'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(ffi.selectionCalls, 1);

    await container.read(extractProgressControllerProvider.notifier).pause();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();

    expect(find.text('Paused'), findsOneWidget);
    expect(find.text('RESUME'), findsOneWidget);
    expect(find.text('Cancel'), findsWidgets);
    expect(
      find.text(
        'Could not prepare the download. Check the connection and try again.',
      ),
      findsNothing,
    );
    expect(container.read(extractPausedProvider), isNotNull);
    expect(container.read(inlineActivityJobIdsProvider), contains('extract'));

    await tester.tap(find.text('Cancel').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(container.read(extractPausedProvider), isNull);
    expect(find.text('Paused'), findsNothing);
    expect(
      container.read(inlineActivityJobIdsProvider),
      isNot(contains('extract')),
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a download that ends after leaving Files still reports', (
    tester,
  ) async {
    final ffi = _FakeFfi()..selectionCompleter = Completer();
    final container = await pumpBrowser(tester, ffi: ffi);
    await tester.longPress(find.text('IMG_2041.HEIC'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('DOWNLOAD'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(ffi.selectionCalls, 1);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(key: rootToastAnchorKey, body: const Text('Backup')),
        ),
      ),
    );
    ffi.selectionCompleter!.complete(const {'success': true});
    await _waitFor(
      tester,
      () => find.text('Prepared download for 1 file').evaluate().isNotEmpty,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('Resume continues the paused download', (tester) async {
    final ffi = _FakeFfi()..selectionCompleter = Completer();
    final delivered = <Map<String, dynamic>>[];
    final container = await pumpBrowser(
      tester,
      ffi: ffi,
      overrides: [
        extractResultDelivererProvider.overrideWithValue((result) async {
          delivered.add(result);
          return null;
        }),
      ],
    );
    await tester.longPress(find.text('IMG_2041.HEIC'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('DOWNLOAD'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await container.read(extractProgressControllerProvider.notifier).pause();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('RESUME'), findsOneWidget);

    ffi
      ..succeedSelection = true
      ..selectionResult = const {
        'success': true,
        'local_path': 'blob:https://syncter.test/archive-1',
        'archive_name': 'restic-selection.zip',
      };
    await tester.tap(find.text('RESUME'));
    await tester.pump();
    await _waitFor(tester, () => ffi.selectionCalls >= 2);
    await _waitFor(
      tester,
      () => find.text('Prepared download for 1 file').evaluate().isNotEmpty,
    );
    expect(
      delivered.single['local_path'],
      'blob:https://syncter.test/archive-1',
    );
    expect(delivered.single['archive_name'], 'restic-selection.zip');
    expect(container.read(extractPausedProvider), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets(
    'a paused download resumes on app start and its result reaches the user',
    (tester) async {
      final ffi = _FakeFfi()..succeedSelection = true;
      const paused = TransferRequest(
        id: 'paused-download',
        kind: TransferKinds.extractSelection,
        repositoryId: 'local-backup',
        snapshotId: 'snap-1',
        paths: ['/Photos/IMG_2041.HEIC'],
      );
      final store = _MemoryStore()..entries.add(paused);
      final delivered = <Map<String, dynamic>>[];
      final container = await pumpBrowser(
        tester,
        ffi: ffi,
        store: store,
        overrides: [
          extractResultDelivererProvider.overrideWithValue((result) async {
            delivered.add(result);
            return null;
          }),
        ],
      );
      // The screen is on its Files tab, not the paused selection bar.
      expect(find.text('RESUME'), findsNothing);

      ffi.selectionResult = const {
        'success': true,
        'local_path': '/tmp/restic-selection/IMG_2041.HEIC',
        'archive_name': 'IMG_2041.HEIC',
      };
      await container
          .read(extractProgressControllerProvider.notifier)
          .resumePending();
      await _waitFor(
        tester,
        () => find.text('Prepared download for 1 file').evaluate().isNotEmpty,
      );
      expect(
        delivered.single['local_path'],
        '/tmp/restic-selection/IMG_2041.HEIC',
      );
      expect(ffi.selectionCalls, 1);
      expect(store.entries, isEmpty);
      expect(container.read(extractPausedProvider), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
    },
  );

  testWidgets('a failed resume reports the error and keeps the paused record', (
    tester,
  ) async {
    final ffi = _FakeFfi()..selectionCompleter = Completer();
    final store = _MemoryStore();
    final container = await pumpBrowser(tester, ffi: ffi, store: store);
    await tester.longPress(find.text('IMG_2041.HEIC'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('DOWNLOAD'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await container.read(extractProgressControllerProvider.notifier).pause();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('RESUME'), findsOneWidget);

    ffi.selectionError = const FfiException(
      'connection refused',
      code: 'NETWORK',
    );
    await tester.tap(find.text('RESUME'));
    await tester.pump();
    await _waitFor(
      tester,
      () => find
          .text(
            'Could not reach the service. Check your connection and try again.',
          )
          .evaluate()
          .isNotEmpty,
    );
    expect(find.text('RETRY'), findsOneWidget);
    expect(container.read(extractPausedProvider), isNotNull);
    expect(store.entries, hasLength(1));

    ffi.selectionError = null;
    ffi.succeedSelection = true;
    ffi.selectionResult = const {
      'success': true,
      'local_path': '',
      'archive_name': 'IMG_2041.HEIC',
    };
    await tester.tap(find.text('RETRY'));
    await tester.pump();
    await _waitFor(
      tester,
      () => find.text('Prepared download for 1 file').evaluate().isNotEmpty,
    );
    expect(ffi.selectionCalls, 3);
    expect(ffi.lastSelectionPaths, ['/Photos/IMG_2041.HEIC']);
    expect(store.entries, isEmpty);
    expect(container.read(extractPausedProvider), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets(
    'a failed download after leaving Files offers Retry with the same files',
    (tester) async {
      final ffi = _FakeFfi()..selectionCompleter = Completer();
      final container = await pumpBrowser(tester, ffi: ffi);
      await tester.longPress(find.text('IMG_2041.HEIC'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('DOWNLOAD'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(ffi.selectionCalls, 1);
      final paths = ffi.lastSelectionPaths;

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(key: rootToastAnchorKey, body: const Text('Files')),
          ),
        ),
      );
      ffi.selectionCompleter!.completeError(
        const FfiException('connection refused', code: 'NETWORK'),
      );
      await _waitFor(
        tester,
        () => find
            .text(
              'Could not reach the service. Check your connection and try again.',
            )
            .evaluate()
            .isNotEmpty,
      );
      expect(find.text('RETRY'), findsOneWidget);

      ffi
        ..succeedSelection = true
        ..selectionResult = const {
          'success': true,
          'local_path': '',
          'archive_name': 'IMG_2041.HEIC',
        };
      await tester.tap(find.text('RETRY'));
      await tester.pump();
      await _waitFor(
        tester,
        () => find.text('Prepared download for 1 file').evaluate().isNotEmpty,
      );
      expect(ffi.selectionCalls, 2);
      expect(ffi.lastSelectionPaths, paths);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
    },
  );

  testWidgets(
    'a download that finishes after leaving Files saves its web archive',
    (tester) async {
      final ffi = _FakeFfi()..selectionCompleter = Completer();
      final delivered = <Map<String, dynamic>>[];
      final container = await pumpBrowser(
        tester,
        ffi: ffi,
        isWeb: true,
        overrides: [
          extractResultDelivererProvider.overrideWithValue((result) async {
            delivered.add(result);
            return null;
          }),
        ],
      );
      await tester.longPress(find.text('IMG_2041.HEIC'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('DOWNLOAD'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(key: rootToastAnchorKey, body: const Text('Files')),
          ),
        ),
      );
      ffi.selectionCompleter!.complete(const {
        'success': true,
        'local_path': 'blob:https://syncter.test/archive-1',
        'archive_name': 'IMG_2041.HEIC',
      });
      await _waitFor(
        tester,
        () => find.text('Prepared download for 1 file').evaluate().isNotEmpty,
      );
      expect(delivered, hasLength(1));
      expect(
        delivered.single['local_path'],
        'blob:https://syncter.test/archive-1',
      );
      expect(find.text('Prepared download for 1 file'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
    },
  );

  testWidgets('the file list fades in again on folder change, not on refresh', (
    tester,
  ) async {
    final ffi = _FakeFfi(dirs: _dirs()..['/Photos/2026'] = [_entry('Jan.jpg')]);
    await pumpBrowser(tester, ffi: ffi);
    await _waitFor(tester, () => find.text('2026').evaluate().isNotEmpty);
    await tester.tap(find.text('2026'));
    // The folder loads on a timer: a fake-clock pump lets it arrive.
    await tester.pump(const Duration(milliseconds: 300));
    await _waitFor(tester, () => find.text('Jan.jpg').evaluate().isNotEmpty);

    final listFade = find.byKey(const ValueKey('/Photos/2026'));
    expect(listFade, findsOneWidget);
    expect(_fadeOpacity(tester, listFade), closeTo(0, 0.01));
    await tester.pump(AppMotion.standard);
    expect(_fadeOpacity(tester, listFade), closeTo(1, 0.01));

    // Rebuild the same folder: the rows keep their fade state.
    final fadeState = tester.state<State>(listFade);
    final screen = tester.state<State>(find.byType(SnapshotBrowserScreen));
    // ignore: invalid_use_of_protected_member
    screen.setState(() {});
    await tester.pump();
    expect(tester.state<State>(listFade), same(fadeState));
    expect(_fadeOpacity(tester, listFade), closeTo(1, 0.01));
  });
}

double _fadeOpacity(WidgetTester tester, Finder fade) {
  return tester
      .widget<Opacity>(
        find.descendant(of: fade, matching: find.byType(Opacity)).first,
      )
      .opacity;
}
