import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart' hide SyncJob;
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/ignore/exclude_rules.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/app_icons.dart';
import 'package:syncter/src/core/widgets/tone/tone_icon.dart';
import 'package:syncter/src/core/widgets/tone/tone_row.dart';
import 'package:syncter/src/core/widgets/tone/tone_tokens.dart';
import 'package:syncter/src/features/folder_sync/application/folder_sync_run_history.dart';
import 'package:syncter/src/features/folder_sync/data/sync_pair_service.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_endpoint.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_enums.dart' as fs;
import 'package:syncter/src/features/folder_sync/domain/sync_pair.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_run.dart';
import 'package:syncter/src/features/sync/domain/sync_types.dart'
    show SyncJob, SyncJobStatus, SyncMode;
import 'package:syncter/src/features/sync/presentation/sync_activity_section.dart';

SyncPair _pair({String id = 'pair-1', String name = 'Documents mirror'}) {
  return SyncPair(
    id: id,
    repositoryId: 'repo-1',
    name: name,
    sources: const [
      SyncEndpoint(
        kind: 'local',
        path: '/Users/me/Documents',
        localPath: '~/Documents',
      ),
    ],
    destinations: const [
      SyncEndpoint(
        kind: 'remote',
        connectionId: 'connection-1',
        remoteName: 'r2',
        path: 'workfiles/documents',
      ),
    ],
    mode: fs.SyncMode.twoWay,
    createdAt: DateTime(2026, 1, 1),
    updatedAt: DateTime(2026, 1, 1),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'a stopped sync run becomes the sync activity row with its pair id',
    () async {
      final database = AppDatabase.test(NativeDatabase.memory());
      addTearDown(database.close);
      final pairs = SyncPairService(database);
      final pair = _pair();
      await pairs.save(pair);
      await pairs.saveRun(
        SyncRun(
          id: 'run-1',
          pairId: pair.id,
          triggerType: 'scheduled',
          mode: fs.SyncMode.twoWay,
          status: fs.SyncRunStatus.failed,
          startedAt: DateTime(2026, 12, 16, 9, 40),
          finishedAt: DateTime(2026, 12, 16, 9, 41),
          errorMessage:
              'SOURCE_UNREADABLE: source folder cannot be read: '
              '/Users/me/Documents (permission)',
        ),
      );

      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          syncPairServiceProvider.overrideWithValue(pairs),
        ],
      );
      addTearDown(container.dispose);
      final jobs = await container.read(folderSyncRunJobsProvider.future);
      expect(jobs, hasLength(1));
      final job = jobs.single;
      expect(job.pairId, pair.id);
      expect(job.pairName, 'Documents mirror');
      expect(job.modeLabel, 'Two-way');
      expect(job.triggerType, 'scheduled');
      expect(job.status, SyncJobStatus.failed);
      expect(job.stopDetail, "Sync stopped · Can't read Documents");
    },
  );

  testWidgets('stopped row keeps the trigger title and muted status line', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final job = SyncJob(
      id: 'run-1',
      repositoryId: 'repo-1',
      pairId: 'pair-1',
      pairName: 'Documents mirror',
      syncMode: SyncMode.twoWay,
      modeLabel: 'Two-way',
      triggerType: 'scheduled',
      status: SyncJobStatus.failed,
      startedAt: DateTime(2026, 12, 16, 9, 40),
      finishedAt: DateTime(2026, 12, 16, 9, 41),
      stopDetail: "Sync stopped · Can't read Documents",
    );
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppThemeBuilder.build(
            preset: AppThemeCatalog.presets.first,
            brightness: Brightness.dark,
          ),
          home: Scaffold(
            body: SizedBox(width: 342, child: SyncJobRow(job: job)),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Two-way · Scheduled'), findsOneWidget);
    final statusFinder = find.text("Sync stopped · Can't read Documents");
    final status = tester.widget<Text>(statusFinder);
    // The design's status line is the muted caption; the rose meaning
    // lives in the refresh tile.
    expect(status.style?.color, tester.element(statusFinder).mono.muted);
    expect(status.style?.fontSize, 12.5);
    expect(status.style?.fontWeight, FontWeight.w400);
    expect(tester.widget<ToneListRow>(find.byType(ToneListRow)).height, 64);
    // The design draws the rose refresh tile and no chevron.
    final leading = tester.widget<ToneTile>(find.byType(ToneTile).first);
    expect(leading.role, ToneRole.rose);
    expect(leading.icon, 'refresh-cw');
    expect(find.byType(QuietGlyph), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('skipped run reads Completed with warnings and lists them', (
    tester,
  ) async {
    final database = AppDatabase.test(NativeDatabase.memory());
    addTearDown(database.close);
    final pairs = SyncPairService(database);
    final pair = _pair();
    await tester.runAsync(() => pairs.save(pair));
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final job = SyncJob(
      id: 'run-1',
      repositoryId: 'repo-1',
      pairId: pair.id,
      pairName: pair.name,
      syncMode: SyncMode.twoWay,
      modeLabel: 'Two-way',
      triggerType: 'scheduled',
      status: SyncJobStatus.done,
      startedAt: DateTime(2026, 12, 16, 9, 40),
      finishedAt: DateTime(2026, 12, 16, 9, 41),
      skippedCount: 3,
      skipped: const [
        BackupPathIssue(
          path: '/Users/me/Documents/draft.docx',
          reason: 'missing',
        ),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          syncPairServiceProvider.overrideWithValue(pairs),
        ],
        child: MaterialApp(
          theme: AppThemeBuilder.build(
            preset: AppThemeCatalog.presets.first,
            brightness: Brightness.dark,
          ),
          home: Scaffold(
            body: SizedBox(width: 342, child: SyncJobRow(job: job)),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Two-way · Scheduled'), findsOneWidget);
    expect(find.text('Completed with warnings'), findsOneWidget);

    await tester.tap(find.text('Completed with warnings'));
    await tester.pumpAndSettle();
    expect(find.text('3 files skipped'), findsOneWidget);
    expect(
      find.text('The rest of Documents mirror is synced.'),
      findsOneWidget,
    );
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
    expect(
      saved!.excludeRules.entries.single.value,
      '/Users/me/Documents/draft.docx',
    );
    expect(saved.excludeRules.entries.single.kind, ExcludeEntryKind.path);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 50));
  });
}
