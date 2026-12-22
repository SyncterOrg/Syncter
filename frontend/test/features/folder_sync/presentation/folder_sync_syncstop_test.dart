import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:riverpod/misc.dart' show Override;
import 'package:syncter/src/core/database/app_database.dart' hide SyncJob;
import 'package:syncter/src/core/ignore/exclude_rules.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_tokens.dart';
import 'package:syncter/src/features/connections/data/connection_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/folder_sync/application/folder_sync_run_history.dart';
import 'package:syncter/src/features/folder_sync/application/folder_sync_runner.dart';
import 'package:syncter/src/features/folder_sync/application/folder_sync_scheduler.dart';
import 'package:syncter/src/features/folder_sync/data/folder_sync_metadata_sync_service.dart';
import 'package:syncter/src/features/folder_sync/data/sync_pair_service.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_endpoint.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_enums.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_pair.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_run.dart';
import 'package:syncter/src/features/folder_sync/presentation/folder_sync_pair_detail_screen.dart';
import 'package:syncter/src/features/folder_sync/presentation/folder_sync_screen.dart';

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

class _RecordingRunner extends FolderSyncRunner {
  _RecordingRunner({required super.pairs})
    : super(
        connections: _UnusedConnections(),
      );

  final List<({String pairId, bool dryRun})> starts = [];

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
  Future<void> cancel(String pairId) async {}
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
  String sourcePath = '/Users/me/Pictures/Edits',
  String sourceLocalPath = '~/Pictures/Edits',
  String destinationPath = 'workfiles/photo-edits',
  List<ExcludeEntry> entries = const [],
}) {
  return SyncPair(
    id: id,
    repositoryId: _repository.id,
    name: name,
    sources: [
      SyncEndpoint(kind: 'local', path: sourcePath, localPath: sourceLocalPath),
    ],
    destinations: [
      SyncEndpoint(
        kind: 'remote',
        connectionId: 'connection-1',
        remoteName: 'r2',
        path: destinationPath,
      ),
    ],
    mode: mode,
    status: status,
    excludeRules: ExcludeRules(entries: entries),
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

  List<Override> overrides() => [
    appDatabaseProvider.overrideWithValue(database),
    syncPairServiceProvider.overrideWithValue(pairs),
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

  Future<void> pumpDetail(WidgetTester tester, SyncPair pair) async {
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
  }

  testWidgets('can\'t read shows the rose card with design copy', (
    tester,
  ) async {
    final pair = _pair(status: SyncPairStatus.error);
    await tester.runAsync(() async {
      await pairs.save(pair);
      await pairs.saveRun(
        SyncRun(
          id: 'run-1',
          pairId: pair.id,
          mode: SyncMode.twoWay,
          status: SyncRunStatus.failed,
          startedAt: DateTime(2026, 12, 16, 9, 40),
          finishedAt: DateTime(2026, 12, 16, 9, 41),
          errorMessage:
              'SOURCE_UNREADABLE: source folder cannot be read: '
              '/Users/me/Pictures/Edits (permission)',
        ),
      );
    });
    await pumpDetail(tester, pair);
    await _waitFor(
      tester,
      () => find.text('SYNC STOPPED').evaluate().isNotEmpty,
    );

    expect(find.text("Syncter can't read “Edits”"), findsOneWidget);
    expect(find.text('Nothing was changed.'), findsOneWidget);
    expect(find.text('CHOOSE THE FOLDER AGAIN'), findsOneWidget);
    expect(find.text('TRY AGAIN'), findsOneWidget);
    expect(find.text('Two-way · Sync stopped'), findsOneWidget);
    expect(find.text('Last run · Sync stopped'), findsOneWidget);
    // The raw engine text never reaches the screen.
    expect(find.textContaining('source folder cannot be read'), findsNothing);
    // The design draws nothing else on the phone's stopped state.
    expect(find.text('RUN NOW'), findsNothing);
    expect(find.text('No unresolved conflicts.'), findsNothing);
    expect(find.text('RECENT RUNS'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 50));
  });

  testWidgets("can't write names the destination and the other button", (
    tester,
  ) async {
    final pair = _pair(
      status: SyncPairStatus.error,
      destinationPath: 'workfiles/Backup',
    );
    await tester.runAsync(() async {
      await pairs.save(pair);
      await pairs.saveRun(
        SyncRun(
          id: 'run-1',
          pairId: pair.id,
          mode: SyncMode.twoWay,
          status: SyncRunStatus.failed,
          startedAt: DateTime(2026, 12, 16, 9, 40),
          finishedAt: DateTime(2026, 12, 16, 9, 41),
          errorMessage:
              'DEST_PERMISSION_DENIED: destination folder cannot be written: '
              'workfiles/Backup',
        ),
      );
    });
    await pumpDetail(tester, pair);
    await _waitFor(
      tester,
      () => find.text('CHOOSE ANOTHER FOLDER').evaluate().isNotEmpty,
    );
    expect(find.text("Syncter can't write to “Backup”"), findsOneWidget);
    expect(find.text('CHOOSE THE FOLDER AGAIN'), findsNothing);
    expect(find.text('TRY AGAIN'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 50));
  });

  testWidgets('a pair into the storage of a backup says why it stopped', (
    tester,
  ) async {
    final pair = _pair(status: SyncPairStatus.error);
    final run = SyncRun(
      id: 'run-1',
      pairId: pair.id,
      mode: SyncMode.twoWay,
      status: SyncRunStatus.failed,
      startedAt: DateTime(2026, 12, 16, 9, 40),
      finishedAt: DateTime(2026, 12, 16, 9, 41),
      errorMessage:
          'BACKUP_STORAGE: the destination folder is in the storage of a '
          'backup or holds one',
    );
    late SyncPairRecord row;
    await tester.runAsync(() async {
      await pairs.save(pair);
      await pairs.saveRun(run);
      row = await database.select(database.syncPairs).getSingle();
    });
    expect(
      folderSyncRunJob(run: run, pair: row).stopDetail,
      'Sync stopped · A backup is stored there',
    );
    await pumpDetail(tester, pair);
    await _waitFor(
      tester,
      () => find
          .text(
            'A folder of this pair is in the storage of a backup or holds '
            'one. A sync there can destroy the backup. Nothing was changed. '
            'Choose another folder.',
          )
          .evaluate()
          .isNotEmpty,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 50));
  });

  testWidgets('Try again on the stopped card runs the pair', (tester) async {
    final pair = _pair(mode: SyncMode.copy, status: SyncPairStatus.error);
    await tester.runAsync(() async {
      await pairs.save(pair);
      await pairs.saveRun(
        SyncRun(
          id: 'run-1',
          pairId: pair.id,
          mode: SyncMode.copy,
          status: SyncRunStatus.failed,
          startedAt: DateTime(2026, 12, 16, 9, 40),
          finishedAt: DateTime(2026, 12, 16, 9, 41),
          errorMessage: 'SOURCE_UNREADABLE: source folder cannot be read: x',
        ),
      );
    });
    await pumpDetail(tester, pair);
    await _waitFor(
      tester,
      () => find.text('TRY AGAIN').evaluate().isNotEmpty,
    );
    await tester.tap(find.text('TRY AGAIN'));
    await tester.pump();
    await _waitFor(tester, () => runner.starts.isNotEmpty);
    expect(runner.starts.single.pairId, pair.id);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 50));
  });

  testWidgets('files skipped lists them with Try again and Always skip', (
    tester,
  ) async {
    final pair = _pair(mode: SyncMode.copy);
    const skippedJson = {
      'filesDone': 1240,
      'bytesDone': 412000000,
      'skipped_count': 3,
      'skipped': [
        {
          'path': '/Users/me/Pictures/Edits/Mail/Outlook.pst',
          'reason': 'in_use',
        },
        {
          'path': '/Users/me/Pictures/Edits/HR/salaries.xlsx',
          'reason': 'permission',
        },
        {
          'path': '/Users/me/Pictures/Edits/draft.docx',
          'reason': 'missing',
        },
      ],
    };
    await tester.runAsync(() async {
      await pairs.save(pair);
      await pairs.saveRun(
        SyncRun(
          id: 'run-1',
          pairId: pair.id,
          mode: SyncMode.copy,
          status: SyncRunStatus.success,
          startedAt: DateTime(2026, 12, 16, 9, 40),
          finishedAt: DateTime(2026, 12, 16, 9, 41),
          statsJson: jsonEncode(skippedJson),
        ),
      );
    });
    await pumpDetail(tester, pair);
    await _waitFor(
      tester,
      () => find.text('3 files skipped · View').evaluate().isNotEmpty,
    );
    expect(find.text('Last run · Completed with warnings'), findsOneWidget);

    await tester.tap(find.text('3 files skipped · View'));
    await tester.pumpAndSettle();
    expect(find.text('3 files skipped'), findsOneWidget);
    expect(find.text('The rest of Photo edits is synced.'), findsOneWidget);
    expect(find.text('Outlook.pst'), findsOneWidget);
    expect(
      find.text('Open in another app · /Users/me/Pictures/Edits/Mail'),
      findsOneWidget,
    );
    expect(
      find.text('No permission · /Users/me/Pictures/Edits/HR'),
      findsOneWidget,
    );
    expect(
      find.text('Deleted during the sync · /Users/me/Pictures/Edits'),
      findsOneWidget,
    );
    expect(find.text('TRY AGAIN'), findsOneWidget);
    expect(find.text('Always skip these files'), findsOneWidget);

    await tester.tap(find.text('Always skip these files'));
    await tester.pumpAndSettle();
    SyncPair? saved;
    for (var i = 0; i < 100; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      saved =
          await tester.runAsync<SyncPair?>(() => pairs.get(pair.id)) ?? saved;
      if (saved != null && saved.excludeRules.entries.isNotEmpty) break;
      await tester.pump();
    }
    expect(saved, isNotNull);
    final entries = saved!.excludeRules.entries;
    expect(entries, hasLength(3));
    expect(
      entries.map((entry) => entry.kind).toSet(),
      {ExcludeEntryKind.path},
    );
    expect(
      entries.map((entry) => entry.value).toSet(),
      {
        '/Users/me/Pictures/Edits/Mail/Outlook.pst',
        '/Users/me/Pictures/Edits/HR/salaries.xlsx',
        '/Users/me/Pictures/Edits/draft.docx',
      },
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 50));
  });

  testWidgets('combined run reads 3 skipped · 3 warnings · View', (
    tester,
  ) async {
    final pair = _pair(mode: SyncMode.copy);
    const stats = {
      'filesDone': 1240,
      'bytesDone': 412000000,
      'skipped_count': 3,
      'skipped': [
        {'path': '/Users/me/Pictures/Edits/draft.docx', 'reason': 'missing'},
      ],
      'ignore_problems': [
        {'file': '/Users/me/Pictures/Edits/.stignore', 'kind': 'invalid_line', 'line': 3},
        {'file': '/Users/me/Pictures/Edits/.gitignore', 'kind': 'unreadable'},
        {
          'file': '/Users/me/Pictures/Edits/sub/.stignore',
          'kind': 'include_cycle',
          'include': 'shared.ignore',
        },
      ],
    };
    await tester.runAsync(() async {
      await pairs.save(pair);
      await pairs.saveRun(
        SyncRun(
          id: 'run-1',
          pairId: pair.id,
          mode: SyncMode.copy,
          status: SyncRunStatus.success,
          startedAt: DateTime(2026, 12, 16, 9, 40),
          finishedAt: DateTime(2026, 12, 16, 9, 41),
          statsJson: jsonEncode(stats),
        ),
      );
    });
    await pumpDetail(tester, pair);
    await _waitFor(
      tester,
      () => find.text('3 skipped · 3 warnings · View').evaluate().isNotEmpty,
    );
    expect(find.text('Last run · Completed with warnings'), findsOneWidget);
    await tester.tap(find.text('3 skipped · 3 warnings · View'));
    await tester.pumpAndSettle();
    // The combined details list Files skipped above Ignore files.
    expect(find.text('FILES SKIPPED'), findsOneWidget);
    expect(find.text('IGNORE FILES'), findsOneWidget);
    expect(find.text('Edit rules'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 50));
  });

  testWidgets('skipped line uses the exact capped count', (tester) async {
    final pair = _pair(mode: SyncMode.copy);
    final stats = <String, dynamic>{
      'filesDone': 10,
      'bytesDone': 20,
      'skipped_count': 250,
      'skipped': [
        {'path': '/Users/me/Pictures/Edits/draft.docx', 'reason': 'missing'},
      ],
    };
    await tester.runAsync(() async {
      await pairs.save(pair);
      await pairs.saveRun(
        SyncRun(
          id: 'run-1',
          pairId: pair.id,
          mode: SyncMode.copy,
          status: SyncRunStatus.success,
          startedAt: DateTime(2026, 12, 16, 9, 40),
          finishedAt: DateTime(2026, 12, 16, 9, 41),
          statsJson: jsonEncode(stats),
        ),
      );
    });
    await pumpDetail(tester, pair);
    await _waitFor(
      tester,
      () => find.text('250 files skipped · View').evaluate().isNotEmpty,
    );
    expect(find.text('3 files skipped · View'), findsNothing);
    await tester.tap(find.text('250 files skipped · View'));
    await tester.pumpAndSettle();
    expect(find.text('250 files skipped'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 50));
  });

  testWidgets('stopped pair row reads the rose status line', (
    tester,
  ) async {
    final stopped = _pair(
      id: 'pair-stopped',
      name: 'Documents mirror',
      mode: SyncMode.copy,
      status: SyncPairStatus.error,
      sourcePath: '/Users/me/Documents',
      sourceLocalPath: '~/Documents',
      destinationPath: 'workfiles/documents',
    );
    final other = _pair(
      id: 'pair-2',
      name: 'Photo edits',
      mode: SyncMode.twoWay,
      status: SyncPairStatus.idle,
    );
    final risky = _pair(
      id: 'pair-3',
      name: 'Music',
      status: SyncPairStatus.error,
    );
    await tester.runAsync(() async {
      await pairs.save(stopped);
      await pairs.save(other);
      await pairs.save(risky);
      await pairs.saveRun(
        SyncRun(
          id: 'run-2',
          pairId: risky.id,
          mode: SyncMode.twoWay,
          status: SyncRunStatus.failed,
          startedAt: DateTime(2026, 12, 16, 9, 40),
          finishedAt: DateTime(2026, 12, 16, 9, 41),
          errorMessage: 'BACKUP_STORAGE: the source folder holds one',
        ),
      );
      await pairs.saveRun(
        SyncRun(
          id: 'run-1',
          pairId: stopped.id,
          mode: SyncMode.copy,
          status: SyncRunStatus.failed,
          startedAt: DateTime(2026, 12, 16, 9, 40),
          finishedAt: DateTime(2026, 12, 16, 9, 41),
          errorMessage:
              'SOURCE_UNREADABLE: source folder cannot be read: '
              '/Users/me/Documents (permission)',
        ),
      );
    });
    setSize(tester, const Size(390, 900));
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
      () =>
          find
              .text("Sync stopped · Can't read Documents")
              .evaluate()
              .isNotEmpty,
    );
    final status = tester.widget<Text>(
      find.text("Sync stopped · Can't read Documents"),
    );
    expect(status.style?.color, ToneRole.rose.accent(Brightness.dark));
    expect(find.text('Two-way · Up to date'), findsOneWidget);
    expect(
      find.text('Sync stopped · A backup is stored there'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 50));
  });
}
