import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart' hide SyncJob;
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/features/activity/application/activity_history.dart';
import 'package:syncter/src/features/activity/application/activity_jobs.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/dashboard/presentation/activity_screen.dart';
import 'package:syncter/src/features/sync/domain/sync_types.dart';
import 'package:syncter/src/features/sync/presentation/sync_activity_section.dart';
import 'package:syncter/src/features/sync/presentation/sync_settings_screen.dart';

const _repository = RepositoryConfig(
  id: 'repo-1',
  name: 'Personal archive',
  path: '/home/alex/Backups',
);

void main() {
  late AppDatabase database;

  setUp(() => database = AppDatabase.test(NativeDatabase.memory()));
  tearDown(() => database.close());

  Future<void> addPair(String id, {String repositoryId = 'repo-1'}) => database
      .into(database.syncPairs)
      .insert(
        SyncPairsCompanion.insert(
          id: id,
          name: id,
          repositoryId: repositoryId,
          sourcesJson: const Value('[]'),
          destinationsJson: const Value('[]'),
          mode: const Value('copy'),
          createdAt: 0,
          updatedAt: 0,
        ),
      );

  Future<void> addRuns(String pairId, int count) => database.batch(
    (batch) => batch.insertAll(database.syncRuns, [
      for (var i = 0; i < count; i++)
        SyncRunsCompanion.insert(
          id: '$pairId-$i',
          pairId: pairId,
          triggerType: const Value('onFileChange'),
          mode: const Value('copy'),
          status: const Value('success'),
          startedAt: i,
        ),
    ]),
  );

  Future<void> addJob(
    String id, {
    required int createdAt,
    String status = 'done',
    String? skipped,
  }) => database
      .into(database.syncJobs)
      .insert(
        SyncJobsCompanion.insert(
          id: id,
          repositoryId: 'repo-1',
          syncMode: const Value('backup'),
          triggerType: const Value('scheduled'),
          status: Value(status),
          skippedJson: Value(skipped),
          createdAt: createdAt,
          finishedAt: Value(createdAt),
        ),
      );

  ProviderContainer containerFor() {
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        repositorySnapshotsProvider(_repository)
            .overrideWith((ref) async => const []),
        activityJobsProvider.overrideWithValue(const []),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  test('Activity reads the newest rows, and more when asked', () async {
    await addPair('pair');
    await addPair('pin-files');
    await addPair('other', repositoryId: 'repo-2');
    await addRuns('pair', 450);
    await addRuns('pin-files', 3);
    await addRuns('other', 3);
    final container = containerFor();
    Future<List<ActivityFeedItem>> read() =>
        container.read(activityFeedProvider(_repository).future);

    var items = await read();
    expect(items, hasLength(200));
    expect(items.first.id, 'folder-pair-449');
    expect(items.map((item) => item.pairId).toSet(), {'pair'});

    for (final expected in [400, 450]) {
      container.read(historyLimitProvider('repo-1').notifier).showOlder();
      items = await read();
      expect(items, hasLength(expected));
    }
  });

  test('an older failure is not hidden behind plain backups', () async {
    await addJob('failed', createdAt: 1, status: 'failed');
    await addJob(
      'skipped',
      createdAt: 2,
      skipped: '{"skipped_count":2,"skipped":[],"empty_sources":[]}',
    );
    for (var i = 0; i < 210; i++) {
      await addJob(
        'plain-$i',
        createdAt: 10 + i,
        skipped: i.isEven
            ? null
            : '{"skipped_count":0,"skipped":[],"empty_sources":[]}',
      );
    }
    final items = await containerFor().read(
      activityFeedProvider(_repository).future,
    );
    expect(items.map((item) => item.id), ['sync-skipped', 'sync-failed']);
  });

  testWidgets('the Activity screen offers older rows and keeps the list', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 844);
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await addPair('pair');
      await addRuns('pair', 250);
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: containerFor(),
        child: MaterialApp(
          theme: AppThemeBuilder.build(
            preset: AppThemeCatalog.presets.first,
            brightness: Brightness.dark,
          ),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.3)),
            child: child!,
          ),
          home: const ActivityScreen(repository: _repository),
        ),
      ),
    );
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump();
      }
    }

    await settle();
    final rows = find.text('Folder sync success', skipOffstage: false);
    expect(rows, findsNWidgets(200));
    await tester.scrollUntilVisible(find.text('Show older'), 4000);
    await tester.tap(find.text('Show older'));
    await tester.pump();
    expect(rows, findsNWidgets(200));
    await settle();
    expect(rows, findsNWidgets(250));
    expect(find.text('Show older'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('Sync activity follows new runs and backups', () async {
    await addPair('pair');
    final container = containerFor();
    final lengths = <int>[];
    container.listen(syncJobHistoryProvider, (_, next) {
      if (next.hasValue && !next.isLoading) {
        lengths.add(next.requireValue.length);
      }
    }, fireImmediately: true);
    await container.read(syncJobHistoryProvider.future);

    Future<void> until(int length) async {
      for (var i = 0; i < 300 && lengths.lastOrNull != length; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(lengths.lastOrNull, length);
    }

    await until(0);
    await addRuns('pair', 1);
    await until(1);
    await addJob('job', createdAt: 5);
    await until(2);
  });

  testWidgets('Sync activity shows ten rows, then the older ones', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          syncJobHistoryProvider.overrideWith(
            (ref) async => [
              for (var i = 0; i < 12; i++)
                SyncJob(
                  id: '$i',
                  repositoryId: 'repo-1',
                  syncMode: SyncMode.backup,
                  triggerType: 'manual',
                  status: SyncJobStatus.done,
                  createdAt: DateTime(2026),
                ),
            ],
          ),
        ],
        child: MaterialApp(
          theme: AppThemeBuilder.build(
            preset: AppThemeCatalog.presets.first,
            brightness: Brightness.light,
          ),
          home: const SyncSettingsScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    final rows = find.byType(SyncJobRow, skipOffstage: false);
    expect(rows, findsNWidgets(10));
    await tester.scrollUntilVisible(find.text('Show older'), 200);
    await tester.tap(find.text('Show older'));
    await tester.pump();
    expect(rows, findsNWidgets(12));
    expect(find.text('Show older'), findsNothing);
  });
}
