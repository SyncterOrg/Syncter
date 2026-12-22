import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_button.dart';
import 'package:syncter/src/core/widgets/tone/tone_card.dart';
import 'package:syncter/src/core/widgets/tone/tone_sheet.dart';
import 'package:syncter/src/features/connections/data/connection_service.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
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
import 'package:syncter/src/features/folder_sync/presentation/folder_sync_pair_edit_screen.dart';
import 'package:syncter/src/features/folder_sync/presentation/folder_sync_screen.dart';

import '../../../support/text_fit.dart';

class _UnusedConnections implements ConnectionService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _UnusedRepositories implements RepositoryConfigService {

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

class _RecordingRunner extends FolderSyncRunner {
  _RecordingRunner({required super.pairs})
    : super(
        connections: _UnusedConnections(),
        repositories: _UnusedRepositories(),
      );

  final List<({String pairId, bool dryRun, bool resync, String resyncMode})>
  starts = [];

  @override
  Future<SyncRun> start(
    String pairId, {
    bool dryRun = false,
    String trigger = 'manual',
    bool resync = false,
    String resyncMode = 'newer',
    String? confirmReviewId,
  }) async {
    starts.add((
      pairId: pairId,
      dryRun: dryRun,
      resync: resync,
      resyncMode: resyncMode,
    ));
    return SyncRun(
      id: 'run-$pairId',
      pairId: pairId,
      triggerType: trigger,
      mode: SyncMode.twoWay,
      status: SyncRunStatus.running,
      startedAt: DateTime.now(),
    );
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
    // Advance the fake clock so route and toast animations can finish.
    await tester.pump(const Duration(milliseconds: 16));
  }
  expect(condition(), isTrue);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await loadToneTestFonts();
  });
  late AppDatabase database;
  late SyncPairService pairs;

  setUp(() {
    database = AppDatabase.test(NativeDatabase.memory());
    pairs = SyncPairService(database);
  });

  tearDown(() async {
    await database.close();
  });

  Future<_RecordingRunner> pumpFolderSync(
    WidgetTester tester, {
    Size size = const Size(390, 844),
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    final runner = _RecordingRunner(pairs: pairs);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          syncPairServiceProvider.overrideWithValue(pairs),
          folderSyncRunnerProvider.overrideWithValue(runner),
          folderSyncSchedulerProvider.overrideWithValue(
            FolderSyncScheduler(pairs: pairs, runner: runner),
          ),
          folderSyncMetadataSyncServiceProvider.overrideWithValue(
            _NoopMetadata(),
          ),
        ],
        child: MaterialApp(
          theme: _theme(),
          home: const FolderSyncScreen(repository: _repository),
        ),
      ),
    );
    await tester.pump();
    return runner;
  }

  testWidgets('folder sync shows readable pair rows and empty state', (
    tester,
  ) async {
    await pumpFolderSync(tester);
    await _waitFor(
      tester,
      () => find.text('No folder sync pairs').evaluate().isNotEmpty,
    );
    expect(
      find.text(
        'Mirror a working folder to this backup\'s storage without sending '
        'file data through Syncter cloud.',
      ),
      findsOneWidget,
    );

    await tester.runAsync(() => pairs.save(_pair()));
    await _waitFor(
      tester,
      () => find.text('Photo edits').evaluate().isNotEmpty,
    );
    expect(
      find.text('~/Pictures/Edits → workfiles/photo-edits'),
      findsOneWidget,
    );
    expect(find.text('Two-way · Up to date'), findsOneWidget);
    expect(find.byTooltip('Run now'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('pair detail shows readable conflict and run rows', (
    tester,
  ) async {
    final pair = _pair();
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
      await pairs.saveRun(
        SyncRun(
          id: 'run-1',
          pairId: pair.id,
          mode: SyncMode.twoWay,
          status: SyncRunStatus.success,
          startedAt: DateTime.now(),
          finishedAt: DateTime.now(),
          statsJson: '{"filesDone":1240,"bytesDone":432013312}',
        ),
      );
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 900);
    addTearDown(tester.view.reset);
    final runner = _RecordingRunner(pairs: pairs);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          syncPairServiceProvider.overrideWithValue(pairs),
          folderSyncRunnerProvider.overrideWithValue(runner),
          folderSyncSchedulerProvider.overrideWithValue(
            FolderSyncScheduler(pairs: pairs, runner: runner),
          ),
          folderSyncMetadataSyncServiceProvider.overrideWithValue(
            _NoopMetadata(),
          ),
        ],
        child: MaterialApp(
          theme: _theme(),
          home: FolderSyncPairDetailScreen(pair: pair, repository: _repository),
        ),
      ),
    );
    await tester.pump();
    await _waitFor(
      tester,
      () => find.text('Local side · Unresolved').evaluate().isNotEmpty,
    );
    expect(find.text('Edits/IMG_0412.jpg'), findsOneWidget);
    expect(find.text('Local side · Unresolved'), findsOneWidget);
    expect(find.text('Succeeded'), findsOneWidget);
    expect(find.byTooltip('Resolve conflict'), findsOneWidget);
    expect(find.text('Delete pair'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets(
    'deleting a pair hides the row at once and commits after expiry',
    (tester) async {
      final pair = _pair();
      await tester.runAsync(() => pairs.save(pair));
      await pumpFolderSync(tester);
      await _waitFor(
        tester,
        () => find.text('Photo edits').evaluate().isNotEmpty,
      );

      await tester.tap(find.text('Photo edits'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await _waitFor(
        tester,
        () => find.text('Delete pair').evaluate().isNotEmpty,
      );

      await tester.tap(find.text('Delete pair'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('Pair deleted'), findsOneWidget);
      expect(
        find.text('Files already on the backend are not deleted.'),
        findsOneWidget,
      );
      expect(find.text('UNDO'), findsOneWidget);
      expect(find.text('Photo edits'), findsNothing);
      final stillThere = await tester.runAsync(() => pairs.get(pair.id));
      expect(stillThere, isNotNull);

      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      await _waitFor(
        tester,
        () => !find.text('Pair deleted').evaluate().isNotEmpty,
      );
      SyncPair? deleted;
      for (var i = 0; i < 100; i++) {
        deleted = await tester.runAsync<SyncPair?>(() => pairs.get(pair.id));
        if (deleted == null) break;
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(deleted, isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 100));
    },
  );

  testWidgets('Undo keeps the pair and never deletes it', (tester) async {
    final pair = _pair();
    await tester.runAsync(() => pairs.save(pair));
    await pumpFolderSync(tester);
    await _waitFor(
      tester,
      () => find.text('Photo edits').evaluate().isNotEmpty,
    );

    await tester.tap(find.text('Photo edits'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await _waitFor(
      tester,
      () => find.text('Delete pair').evaluate().isNotEmpty,
    );
    await tester.tap(find.text('Delete pair'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Photo edits'), findsNothing);

    await tester.tap(find.text('UNDO'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    expect(find.text('Pair deleted'), findsNothing);
    expect(find.text('Photo edits'), findsOneWidget);

    await tester.pump(const Duration(seconds: 6));
    await tester.pump();
    final stored = await tester.runAsync(() => pairs.get(pair.id));
    expect(stored, isNotNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('leaving the screen during the undo window still commits once', (
    tester,
  ) async {
    final pair = _pair();
    await tester.runAsync(() => pairs.save(pair));
    await pumpFolderSync(tester);
    await _waitFor(
      tester,
      () => find.text('Photo edits').evaluate().isNotEmpty,
    );

    await tester.tap(find.text('Photo edits'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await _waitFor(
      tester,
      () => find.text('Delete pair').evaluate().isNotEmpty,
    );
    await tester.tap(find.text('Delete pair'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Pair deleted'), findsOneWidget);

    // Leave Folder sync while the undo window is open. The toast lives on the
    // root overlay and keeps its own timer, so the delete still commits once.
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    unawaited(
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('Away')),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Away'), findsOneWidget);

    await tester.pump(const Duration(seconds: 5));
    SyncPair? deleted;
    for (var i = 0; i < 100; i++) {
      deleted = await tester.runAsync<SyncPair?>(() => pairs.get(pair.id));
      if (deleted == null) break;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(deleted, isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('deleting a second pair replaces the toast and commits both', (
    tester,
  ) async {
    final first = _pair();
    final second = _pair(id: 'pair-2', name: 'Documents mirror');
    await tester.runAsync(() async {
      await pairs.save(first);
      await pairs.save(second);
    });
    await pumpFolderSync(tester);
    await _waitFor(
      tester,
      () => find.text('Documents mirror').evaluate().isNotEmpty,
    );

    await tester.tap(find.text('Photo edits'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await _waitFor(
      tester,
      () => find.text('Delete pair').evaluate().isNotEmpty,
    );
    await tester.tap(find.text('Delete pair'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await tester.tap(find.text('Documents mirror'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await _waitFor(
      tester,
      () => find.text('Delete pair').evaluate().isNotEmpty,
    );
    // The first toast sits above the bottom of the detail; scroll the row up
    // so the second Delete pair tap is not blocked by it.
    await tester.drag(
      find.byType(SingleChildScrollView).last,
      const Offset(0, -320),
    );
    await tester.pump();
    await tester.tap(find.text('Delete pair'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    // A newer toast replaces the first; the first delete commits at once.
    expect(find.text('Pair deleted'), findsOneWidget);

    await tester.pump(const Duration(seconds: 5));
    for (var i = 0; i < 100; i++) {
      final remaining = await tester.runAsync(
        () async => [await pairs.get(first.id), await pairs.get(second.id)],
      );
      if (remaining!.every((pair) => pair == null)) break;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(await tester.runAsync(() => pairs.get(first.id)), isNull);
    expect(await tester.runAsync(() => pairs.get(second.id)), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('new pair validation is a toast, not a dialog', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(600, 1000);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          syncPairServiceProvider.overrideWithValue(pairs),
        ],
        child: MaterialApp(
          theme: _theme(),
          home: const FolderSyncPairEditScreen(repository: _repository),
        ),
      ),
    );
    await tester.pump();
    await _waitFor(
      tester,
      () => find.text('No folder selected').evaluate().isNotEmpty,
    );
    expect(find.text('New sync pair'), findsOneWidget);
    expect(find.text('No folder selected'), findsOneWidget);
    expect(find.text('Choose'), findsOneWidget);
    expect(find.byKey(folderSyncSavePairKey), findsOneWidget);
    expect(find.text('SAVE PAIR'), findsOneWidget);

    await tester.ensureVisible(find.byKey(folderSyncSavePairKey));
    await tester.tap(find.byKey(folderSyncSavePairKey));
    await tester.pump();
    expect(find.text('Add a name and destination path.'), findsOneWidget);
    expect(find.byType(Dialog), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('first two-way run asks which side wins in a review sheet', (
    tester,
  ) async {
    final pair = _pair();
    await tester.runAsync(() => pairs.save(pair));
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final runner = _RecordingRunner(pairs: pairs);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          syncPairServiceProvider.overrideWithValue(pairs),
          folderSyncRunnerProvider.overrideWithValue(runner),
          folderSyncSchedulerProvider.overrideWithValue(
            FolderSyncScheduler(pairs: pairs, runner: runner),
          ),
          folderSyncMetadataSyncServiceProvider.overrideWithValue(
            _NoopMetadata(),
          ),
        ],
        child: MaterialApp(
          theme: _theme(),
          home: FolderSyncPairDetailScreen(pair: pair, repository: _repository),
        ),
      ),
    );
    await tester.pump();
    await _waitFor(tester, () => find.text('RUN NOW').evaluate().isNotEmpty);

    await tester.ensureVisible(find.text('RUN NOW'));
    await tester.tap(find.text('RUN NOW'));
    await tester.pumpAndSettle();

    expect(find.byKey(toneSheetKey), findsOneWidget);
    expect(find.text('First two-way run'), findsOneWidget);
    expect(
      find.text(
        'Choose which side wins files that changed on both sides during the '
        'initial resync. Later runs use the pair conflict policy.',
      ),
      findsOneWidget,
    );
    expect(find.text('Pair'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(toneSheetKey),
        matching: find.text('Photo edits'),
      ),
      findsOneWidget,
    );
    expect(find.text('Mode'), findsOneWidget);
    expect(find.text('Two-way'), findsOneWidget);
    expect(find.text('Last run'), findsOneWidget);
    expect(find.text('No runs yet'), findsOneWidget);
    expect(find.text('Newer wins'), findsOneWidget);
    expect(find.text('Local wins'), findsOneWidget);
    expect(find.text('Remote wins'), findsOneWidget);

    final sheet = find.byKey(toneSheetKey);
    await tester.tap(find.descendant(of: sheet, matching: find.text('CANCEL')));
    await tester.pumpAndSettle();
    expect(find.text('First two-way run'), findsNothing);
    expect(runner.starts, isEmpty);

    await tester.tap(find.text('RUN NOW'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Local wins'));
    await tester.pump();
    await tester.tap(
      find.descendant(of: sheet, matching: find.text('RUN NOW')),
    );
    await tester.pump();
    await _waitFor(tester, () => runner.starts.isNotEmpty);
    expect(runner.starts.single.pairId, pair.id);
    expect(runner.starts.single.resync, isTrue);
    expect(runner.starts.single.resyncMode, 'path1');
    expect(runner.starts.single.dryRun, isFalse);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('actions fit 320 px at 1.3x text scale', (tester) async {
    final pair = _pair();
    await tester.runAsync(() => pairs.save(pair));
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 700);
    addTearDown(tester.view.reset);
    final runner = _RecordingRunner(pairs: pairs);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          syncPairServiceProvider.overrideWithValue(pairs),
          folderSyncRunnerProvider.overrideWithValue(runner),
          folderSyncSchedulerProvider.overrideWithValue(
            FolderSyncScheduler(pairs: pairs, runner: runner),
          ),
          folderSyncMetadataSyncServiceProvider.overrideWithValue(
            _NoopMetadata(),
          ),
        ],
        child: MaterialApp(
          theme: _theme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.3)),
            child: child!,
          ),
          home: FolderSyncPairDetailScreen(pair: pair, repository: _repository),
        ),
      ),
    );
    await tester.pump();
    await _waitFor(tester, () => find.text('RUN NOW').evaluate().isNotEmpty);
    expect(tester.takeException(), isNull);
    expectLabelNotEllipsized(tester, 'RUN NOW');
    expectLabelNotEllipsized(tester, 'DRY RUN');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('desktop gaps, centred facts and button pair widths', (
    tester,
  ) async {
    final pair = _pair();
    await tester.runAsync(() => pairs.save(pair));
    await tester.runAsync(
      () => pairs.saveRun(
        SyncRun(
          id: 'run-1',
          pairId: pair.id,
          mode: SyncMode.twoWay,
          status: SyncRunStatus.success,
          startedAt: DateTime.now(),
          finishedAt: DateTime.now(),
          statsJson: '{"filesDone":1240,"bytesDone":432013312}',
        ),
      ),
    );
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.reset);
    final runner = _RecordingRunner(pairs: pairs);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          syncPairServiceProvider.overrideWithValue(pairs),
          folderSyncRunnerProvider.overrideWithValue(runner),
          folderSyncSchedulerProvider.overrideWithValue(
            FolderSyncScheduler(pairs: pairs, runner: runner),
          ),
          folderSyncMetadataSyncServiceProvider.overrideWithValue(
            _NoopMetadata(),
          ),
        ],
        child: MaterialApp(
          theme: _theme(),
          home: FolderSyncPairDetailScreen(pair: pair, repository: _repository),
        ),
      ),
    );
    await tester.pump();
    await _waitFor(tester, () => find.text('Edit pair').evaluate().isNotEmpty);
    await _waitFor(
      tester,
      () => find.text('Last run · Succeeded').evaluate().isNotEmpty,
    );
    final facts = tester.getRect(
      find.ancestor(of: find.text('Source'), matching: find.byType(ToneCard)),
    );
    final value = tester.getRect(find.text(pair.sources.first.localPath!));
    final label = tester.getRect(find.text('Source'));
    expect(facts.right - value.right, 16);
    expect(label.left - facts.left, 16);
    final lastRun = tester.getRect(
      find.byKey(const ValueKey('pair-last-run-card')),
    );
    expect(lastRun.height, 64);
    expect(lastRun.top - facts.bottom, 24);
    final buttons = find.byType(ToneButton);
    final first = tester.getRect(buttons.at(0));
    final second = tester.getRect(buttons.at(1));
    expect(first.width, 250);
    expect(second.width, 250);
    expect(second.left - first.right, 20);
    expect(first.top - lastRun.bottom, 24);
    final edit = tester.getRect(
      find.ancestor(
        of: find.text('Edit pair'),
        matching: find.byType(ToneGroupCard),
      ),
    );
    expect(edit.top - first.bottom, 16);
    expect(edit.height, 112);
    final recent = tester.getRect(find.text('RECENT RUNS'));
    expect(recent.top - edit.bottom, 24);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });
}
