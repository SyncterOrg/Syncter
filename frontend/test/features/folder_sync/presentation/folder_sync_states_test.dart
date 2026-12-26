import 'dart:convert';

import 'package:drift/native.dart';
import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart' hide SyncJob;
// ignore: depend_on_referenced_packages
import 'package:riverpod/misc.dart' show Override;
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_ignore_rules_card.dart';
import 'package:syncter/src/core/widgets/tone/tone_progress.dart';
import 'package:syncter/src/core/widgets/tone/tone_row.dart';
import 'package:syncter/src/features/connections/data/connection_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/folder_sync/application/folder_sync_runner.dart';
import 'package:syncter/src/features/folder_sync/application/folder_sync_scheduler.dart';
import 'package:syncter/src/features/folder_sync/data/folder_sync_metadata_sync_service.dart';
import 'package:syncter/src/features/folder_sync/data/sync_pair_service.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_conflict.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_endpoint.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_enums.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_pair.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_run.dart';
import 'package:syncter/src/features/folder_sync/presentation/folder_sync_pair_detail_screen.dart';
import 'package:syncter/src/features/folder_sync/presentation/folder_sync_screen.dart';
import 'package:syncter/src/features/permissions/data/storage_access_service.dart';
import 'package:syncter/src/features/sync/domain/sync_types.dart' hide SyncMode;
import 'package:syncter/src/features/sync/domain/sync_types.dart'
    as sync_types
    show SyncMode;
import 'package:syncter/src/features/sync/presentation/sync_activity_section.dart';

import '../../../support/fake_storage_access.dart';
import '../../../support/text_fit.dart';

class _UnusedConnections implements ConnectionService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoopMetadata implements FolderSyncMetadataSyncService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<FolderSyncMetadataSyncResult> sync() async =>
      const FolderSyncMetadataSyncResult(cloudUnavailable: true);
}

class _Picker extends FilePickerPlatform {
  _Picker(this.directory);

  String? directory;
  int calls = 0;

  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    String? initialDirectory,
    AndroidOptions androidOptions = const AndroidOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    calls++;
    return directory;
  }
}

class _ErrorPairs implements SyncPairService {
  @override
  Stream<List<SyncPair>> watchForRepository(String repositoryId) =>
      Stream<List<SyncPair>>.error(Exception('offline'));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecordingRunner extends FolderSyncRunner {
  _RecordingRunner({required super.pairs})
    : super(connections: _UnusedConnections());

  final List<({String pairId, bool dryRun})> starts = [];
  final List<String> resyncModes = [];
  final List<String> cancelled = [];
  final List<({String pairId, String conflictId, String choice})> resolved = [];

  @override
  Future<SyncRun> start(
    String pairId, {
    bool dryRun = false,
    String trigger = 'manual',
    bool resync = false,
    String resyncMode = 'newer',
    String? confirmReviewId,
  }) async {
    starts.add((pairId: pairId, dryRun: dryRun));
    if (resync) resyncModes.add(resyncMode);
    return SyncRun(
      id: 'run-${starts.length}',
      pairId: pairId,
      triggerType: trigger,
      mode: SyncMode.copy,
      dryRun: dryRun,
      status: SyncRunStatus.running,
      startedAt: DateTime.now(),
    );
  }

  @override
  Future<void> cancel(String pairId) async {
    cancelled.add(pairId);
  }

  @override
  Future<void> resolveConflict(
    String pairId,
    SyncConflict conflict,
    String choice,
  ) async {
    resolved.add((pairId: pairId, conflictId: conflict.id, choice: choice));
  }
}

const _repository = RepositoryConfig(
  id: 'repo-1',
  name: 'Work files',
  path: '/backup/workfiles',
);

SyncPair _pair({
  String id = 'pair-1',
  String name = 'Photo edits',
  SyncMode mode = SyncMode.twoWay,
  SyncPairStatus status = SyncPairStatus.idle,
  String? lastRunId,
}) {
  return SyncPair(
    id: id,
    repositoryId: _repository.id,
    name: name,
    sources: const [
      SyncEndpoint(
        kind: 'local',
        path: '/Users/me/Pictures/Edits',
        localPath: '~/Pictures/Edits',
      ),
    ],
    destinations: const [
      SyncEndpoint(
        kind: 'remote',
        connectionId: 'connection-1',
        remoteName: 'r2',
        path: 'workfiles/photo-edits',
      ),
    ],
    mode: mode,
    status: status,
    lastRunId: lastRunId,
    createdAt: DateTime(2026, 1, 1),
    updatedAt: DateTime(2026, 1, 1),
  );
}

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
  setUpAll(loadToneTestFonts);

  late AppDatabase database;
  late SyncPairService pairs;
  late _RecordingRunner runner;

  setUp(() {
    database = AppDatabase.test(NativeDatabase.memory());
    pairs = SyncPairService(database);
    runner = _RecordingRunner(pairs: pairs);
  });

  tearDown(() async {
    await database.close();
  });

  List<Override> overrides({
    SyncPairService? service,
    StorageAccessService? storage,
  }) => [
    storageAccessServiceProvider.overrideWithValue(
      storage ?? FakeStorageAccess(allowed: true),
    ),
    appDatabaseProvider.overrideWithValue(database),
    syncPairServiceProvider.overrideWithValue(service ?? pairs),
    folderSyncRunnerProvider.overrideWithValue(runner),
    folderSyncSchedulerProvider.overrideWithValue(
      FolderSyncScheduler(pairs: pairs, runner: runner),
    ),
    folderSyncMetadataSyncServiceProvider.overrideWithValue(_NoopMetadata()),
  ];

  void setSize(WidgetTester tester, Size size) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
  }

  testWidgets(
    'a pair of another device is turned on with a folder and a side',
    (tester) async {
      final pair = _pair().copyWith(
        enabled: false,
        sources: const [
          SyncEndpoint(
            setUpOn: 'MacBook Pro of the photo studio',
            setUpPath: '/Users/me/Pictures/Edits',
          ),
        ],
      );
      await tester.runAsync(() => pairs.save(pair));
      final previousPicker = FilePickerPlatform.instance;
      final picker = _Picker(null);
      FilePickerPlatform.instance = picker;
      addTearDown(() => FilePickerPlatform.instance = previousPicker);
      setSize(tester, const Size(320, 1400));
      await tester.pumpWidget(
        ProviderScope(
          overrides: overrides(),
          child: MaterialApp(
            theme: _theme(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.3)),
              child: child!,
            ),
            home: FolderSyncPairDetailScreen(
              pair: pair,
              repository: _repository,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(
        find.text('Set up on MacBook Pro of the photo studio'),
        findsOneWidget,
      );
      expect(find.text('/Users/me/Pictures/Edits'), findsOneWidget);
      expect(find.text('RUN NOW'), findsNothing);
      expect(find.text('Edit pair'), findsNothing);
      expect(find.text('Delete pair'), findsOneWidget);
      final turnOn = find.text('TURN ON FOR THIS DEVICE');

      // Closing the picker changes nothing.
      await tester.tap(turnOn);
      await tester.pumpAndSettle();
      expect(
        (await tester.runAsync(() => pairs.get(pair.id)))!.enabled,
        isFalse,
      );

      picker.directory = '/home/me/edits';
      await tester.tap(turnOn);
      await _waitFor(
        tester,
        () => find.text('Remote wins').evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();
      expect(
        (await tester.runAsync(() => pairs.get(pair.id)))!.enabled,
        isFalse,
      );
      await tester.tap(find.text('Remote wins'));
      await tester.pump();
      await tester.tap(find.text('RUN NOW'));
      await _waitFor(tester, () => runner.starts.isNotEmpty);

      expect(runner.resyncModes, ['path2']);
      final stored = (await tester.runAsync(() => pairs.get(pair.id)))!;
      expect(stored.enabled, isTrue);
      expect(stored.setUpOn, isNull);
      expect(stored.sources.single.path, '/home/me/edits');
      expect(stored.updatedAt, pair.updatedAt);
      expect(find.text('Edit pair'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
    },
  );

  testWidgets('Android without file access opens no folder picker', (
    tester,
  ) async {
    final pair = _pair().copyWith(
      enabled: false,
      sources: const [SyncEndpoint(setUpOn: 'MacBook Pro')],
    );
    final previousPicker = FilePickerPlatform.instance;
    final picker = _Picker('/storage/emulated/0/Edits');
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = previousPicker);
    final storage = FakeStorageAccess();
    setSize(tester, const Size(390, 1400));
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides(storage: storage),
        child: MaterialApp(
          theme: _theme(),
          home: FolderSyncPairDetailScreen(pair: pair, repository: _repository),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('TURN ON FOR THIS DEVICE'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(storage.requests, 1);
    expect(picker.calls, 0);
    expectLabelNotEllipsized(
      tester,
      'Allow file access for Syncter in Android settings.',
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('"Always skip" keeps what changed since the page opened', (
    tester,
  ) async {
    final pair = _pair(mode: SyncMode.copy);
    await tester.runAsync(() async {
      await pairs.save(pair);
      await pairs.saveRun(
        SyncRun(
          id: 'run-1',
          pairId: pair.id,
          mode: SyncMode.copy,
          status: SyncRunStatus.success,
          startedAt: DateTime(2026, 1, 2),
          finishedAt: DateTime(2026, 1, 2),
          statsJson:
              '{"skipped_count":1,'
              '"skipped":[{"path":"/data/a.txt","reason":"in_use"}]}',
        ),
      );
    });
    setSize(tester, const Size(390, 1400));
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides(),
        child: MaterialApp(
          theme: _theme(),
          home: FolderSyncPairDetailScreen(pair: pair, repository: _repository),
        ),
      ),
    );
    await _waitFor(
      tester,
      () => find.textContaining('skipped').evaluate().isNotEmpty,
    );
    // The editor, another window or the command line saved this meanwhile.
    await tester.runAsync(() => pairs.save(pair.copyWith(intervalMinutes: 77)));
    tester
        .widget<ToneIgnoreProblemsLine>(find.byType(ToneIgnoreProblemsLine))
        .onSkippedAlwaysSkip!();
    SyncPair? stored;
    for (var i = 0; i < 100; i++) {
      stored = await tester.runAsync<SyncPair?>(() => pairs.get(pair.id));
      if (stored!.excludeRules.isNotEmpty) break;
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(stored!.excludeRules.isEmpty, isFalse);
    expect(stored.intervalMinutes, 77);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('web shows the native-app-only notice', (tester) async {
    setSize(tester, const Size(390, 844));
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides(),
        child: MaterialApp(
          theme: _theme(),
          home: const FolderSyncScreen(repository: _repository, isWeb: true),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Available in the native app'), findsOneWidget);
    expect(
      find.text(
        'Folder sync needs a direct FFI backend connection. The browser build '
        'can browse and restore, but cannot run a sync pair yet.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('load error shows error state with Retry', (tester) async {
    setSize(tester, const Size(390, 844));
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides(service: _ErrorPairs()),
        child: MaterialApp(
          theme: _theme(),
          home: const FolderSyncScreen(repository: _repository),
        ),
      ),
    );
    await _waitFor(
      tester,
      () => find.text('Could not load folder sync pairs').evaluate().isNotEmpty,
    );
    expect(
      find.text(
        'Folder sync pairs could not be loaded. Check the connection and try '
        'again.',
      ),
      findsOneWidget,
    );
    expect(find.text('RETRY'), findsOneWidget);
  });

  testWidgets('running row shows the engine fraction', (tester) async {
    final pair = _pair(
      mode: SyncMode.copy,
      status: SyncPairStatus.syncing,
      lastRunId: 'run-1',
    );
    await tester.runAsync(() async {
      await pairs.save(pair);
      await pairs.saveRun(
        SyncRun(
          id: 'run-1',
          pairId: pair.id,
          mode: SyncMode.copy,
          status: SyncRunStatus.running,
          startedAt: DateTime.now(),
          statsJson: jsonEncode({
            'filesDone': 40,
            'totalFiles': 100,
            'bytesDone': 40,
            'totalBytes': 100,
          }),
        ),
      );
    });
    setSize(tester, const Size(390, 844));
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides(),
        child: MaterialApp(
          theme: _theme(),
          home: const FolderSyncScreen(repository: _repository),
        ),
      ),
    );
    await _waitFor(
      tester,
      () => find.byTooltip('Cancel').evaluate().isNotEmpty,
    );
    await _waitFor(
      tester,
      () => tester
          .widgetList<ToneProgressBar>(find.byType(ToneProgressBar))
          .any((bar) => !bar.indeterminate),
    );
    final bar = tester
        .widgetList<ToneProgressBar>(find.byType(ToneProgressBar))
        .firstWhere((bar) => !bar.indeterminate);
    expect(bar.value, closeTo(0.4, 0.001));
    expect(find.text('Copy · Syncing'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 50));
  });

  testWidgets('right column lists Folder sync and Sync activity', (
    tester,
  ) async {
    final pair = _pair();
    final other = _pair(id: 'pair-2', name: 'Documents mirror');
    await tester.runAsync(() async {
      await pairs.save(pair);
      await pairs.save(other);
    });
    setSize(tester, const Size(1440, 900));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...overrides(),
          syncJobHistoryProvider.overrideWith(
            (ref) async => [
              SyncJob(
                id: 'job-1',
                repositoryId: _repository.id,
                syncMode: sync_types.SyncMode.oneWay,
                triggerType: 'onFileChange',
                status: SyncJobStatus.done,
                progress: 1,
              ),
            ],
          ),
        ],
        child: MaterialApp(
          theme: _theme(),
          home: FolderSyncPairDetailScreen(pair: pair, repository: _repository),
        ),
      ),
    );
    await _waitFor(
      tester,
      () =>
          find.text('FOLDER SYNC').evaluate().isNotEmpty &&
          find.text('SYNC ACTIVITY').evaluate().isNotEmpty &&
          find.text('One-way · File change').evaluate().isNotEmpty,
    );
    expect(find.text('FOLDER SYNC'), findsOneWidget);
    expect(find.text('SYNC ACTIVITY'), findsOneWidget);
    expect(find.text('Documents mirror'), findsOneWidget);
    expect(find.text('One-way · File change'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 50));
  });

  testWidgets('delete pair row has no chevron', (tester) async {
    final pair = _pair();
    await tester.runAsync(() => pairs.save(pair));
    setSize(tester, const Size(390, 900));
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides(),
        child: MaterialApp(
          theme: _theme(),
          home: FolderSyncPairDetailScreen(pair: pair, repository: _repository),
        ),
      ),
    );
    await _waitFor(
      tester,
      () => find.text('Delete pair').evaluate().isNotEmpty,
    );
    final row = tester.widget<ToneListRow>(
      find.widgetWithText(ToneListRow, 'Delete pair'),
    );
    expect(row.showChevron, isFalse);
    final edit = tester.widget<ToneListRow>(
      find.widgetWithText(ToneListRow, 'Edit pair'),
    );
    expect(edit.showChevron, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 50));
  });

  testWidgets('running shows Cancel and the engine fraction', (tester) async {
    final pair = _pair(status: SyncPairStatus.syncing, lastRunId: 'run-1');
    await tester.runAsync(() async {
      await pairs.save(pair);
      await pairs.saveRun(
        SyncRun(
          id: 'run-1',
          pairId: pair.id,
          mode: SyncMode.copy,
          status: SyncRunStatus.running,
          startedAt: DateTime.now(),
          statsJson: jsonEncode({
            'filesDone': 48,
            'totalFiles': 120,
            'bytesDone': 164,
            'totalBytes': 410,
          }),
        ),
      );
    });
    setSize(tester, const Size(390, 900));
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides(),
        child: MaterialApp(
          theme: _theme(),
          home: FolderSyncPairDetailScreen(pair: pair, repository: _repository),
        ),
      ),
    );
    await _waitFor(
      tester,
      () => find.text('Last run · Running').evaluate().isNotEmpty,
    );
    await _waitFor(
      tester,
      () => tester
          .widgetList<ToneProgressBar>(find.byType(ToneProgressBar))
          .any((bar) => !bar.indeterminate),
    );
    final bar = tester
        .widgetList<ToneProgressBar>(find.byType(ToneProgressBar))
        .firstWhere((bar) => !bar.indeterminate);
    expect(bar.value, closeTo(164 / 410, 0.001));
    expect(find.text('CANCEL'), findsOneWidget);
    await tester.tap(find.text('CANCEL'));
    await tester.pump();
    await _waitFor(tester, () => runner.cancelled.contains(pair.id));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 50));
  });

  testWidgets('Dry run and conflict actions reach the runner', (tester) async {
    final pair = _pair(mode: SyncMode.copy);
    await tester.runAsync(() async {
      await pairs.save(pair);
      await pairs.saveConflict(
        SyncConflict(
          id: 'conflict-1',
          pairId: pair.id,
          runId: 'run-1',
          path: 'Edits/IMG_0412.jpg',
          localMetaJson: '{"side":"local"}',
        ),
      );
    });
    setSize(tester, const Size(390, 1000));
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides(),
        child: MaterialApp(
          theme: _theme(),
          home: FolderSyncPairDetailScreen(pair: pair, repository: _repository),
        ),
      ),
    );
    await _waitFor(
      tester,
      () => find.text('Edits/IMG_0412.jpg').evaluate().isNotEmpty,
    );
    await tester.ensureVisible(find.text('DRY RUN'));
    await tester.tap(find.text('DRY RUN'));
    await tester.pump();
    await _waitFor(tester, () => runner.starts.isNotEmpty);
    expect(runner.starts.single.dryRun, isTrue);

    await tester.tap(find.byTooltip('Resolve conflict'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep local'));
    await tester.pump();
    await _waitFor(tester, () => runner.resolved.isNotEmpty);
    expect(runner.resolved.single.choice, 'local');
    expect(find.text('Conflict resolved: local kept.'), findsOneWidget);

    await tester.tap(find.byTooltip('Resolve conflict'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep both'));
    await tester.pump();
    await _waitFor(tester, () => runner.resolved.length == 2);
    expect(runner.resolved.last.choice, 'both');

    await tester.tap(find.byTooltip('Resolve conflict'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dismiss'));
    await tester.pump();
    await _waitFor(
      tester,
      () => find.text('No unresolved conflicts.').evaluate().isNotEmpty,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
  });
}
