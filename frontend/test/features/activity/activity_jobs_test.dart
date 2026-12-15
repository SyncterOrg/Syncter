import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_tokens.dart';
import 'package:syncter/src/features/activity/application/activity_jobs.dart';
import 'package:syncter/src/features/activity/presentation/activity_widgets.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/folder_sync/application/folder_sync_runner.dart';
import 'package:syncter/src/features/folder_sync/data/sync_pair_service.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_pair.dart';
import 'package:syncter/src/features/sync/application/maintenance_runner.dart';

class _FakeMaintenance implements MaintenanceRunner {
  @override
  final ValueNotifier<MaintenanceJob?> currentJob =
      ValueNotifier<MaintenanceJob?>(null);

  int cancels = 0;

  @override
  Future<void> cancelCurrent() async {
    cancels++;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeFolderRunner implements FolderSyncRunner {
  final running = <String>{};
  int cancels = 0;

  @override
  bool isRunning(String pairId) => running.contains(pairId);

  @override
  Future<void> cancel(String pairId) async {
    cancels++;
    running.remove(pairId);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePairService implements SyncPairService {
  _FakePairService(this.pairs);

  final List<SyncPair> pairs;

  @override
  Future<List<SyncPair>> all() async => pairs;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

ActivityJob _job(
  String id, {
  double? fraction,
  bool queued = false,
  String title = 'Backing up MacBook Pro',
  Future<void> Function()? onPause,
  Future<void> Function()? onCancel,
}) {
  return ActivityJob(
    id: id,
    role: queued ? ToneRole.amber : ToneRole.device,
    icon: queued ? 'brush-cleaning' : 'hard-drive-upload',
    title: title,
    subtitle: queued ? 'Queued · starts after the backup' : '1 of 10 files',
    fraction: fraction,
    queued: queued,
    onPause: onPause,
    onCancel: onCancel,
  );
}

void main() {
  test(
    'registered jobs drive activityJobsProvider and activeJobCountProvider',
    () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(container.read(activeJobCountProvider), 0);

      container
          .read(activityJobsProvider.notifier)
          .register(_job('one', fraction: 0.42));
      expect(container.read(activityJobsProvider), hasLength(1));
      expect(container.read(activeJobCountProvider), 1);

      container.read(activityJobsProvider.notifier).register(_job('two'));
      expect(container.read(activeJobCountProvider), 2);

      container.read(activityJobsProvider.notifier).remove('one');
      expect(container.read(activeJobCountProvider), 1);
      expect(container.read(activityJobsProvider).single.id, 'two');
    },
  );

  test(
    'a running maintenance check or cleanup appears as a job and cancels',
    () async {
      final maintenance = _FakeMaintenance();
      final container = ProviderContainer(
        overrides: [maintenanceRunnerProvider.overrideWithValue(maintenance)],
      );
      addTearDown(container.dispose);

      const repository = RepositoryConfig(
        id: 'repo-1',
        name: 'Work files',
        path: '/work',
        password: 'pw',
      );

      expect(container.read(activityJobsProvider), isEmpty);

      maintenance.currentJob.value = MaintenanceJob(
        repository: repository,
        kind: MaintenanceJobKind.cleanup,
        startedAt: DateTime(2026, 12, 15, 9, 41),
        cancellable: true,
      );
      await pumpEventQueue();

      final cleanup = container.read(activityJobsProvider).single;
      expect(cleanup.title, 'Cleanup · Work files');
      expect(cleanup.icon, 'brush-cleaning');
      expect(cleanup.role, ToneRole.amber);
      expect(container.read(activeJobCountProvider), 1);

      await cleanup.onCancel!();
      expect(maintenance.cancels, 1);

      maintenance.currentJob.value = MaintenanceJob(
        repository: repository,
        kind: MaintenanceJobKind.check,
        startedAt: DateTime(2026, 12, 15, 9, 42),
        cancellable: true,
      );
      await pumpEventQueue();

      final check = container.read(activityJobsProvider).single;
      expect(check.title, 'Health check · Work files');
      expect(check.icon, 'shield-check');
      expect(check.role, ToneRole.cloud);

      maintenance.currentJob.value = null;
      await pumpEventQueue();
      expect(container.read(activityJobsProvider), isEmpty);
      expect(container.read(activeJobCountProvider), 0);
    },
  );

  test('a running folder-sync run appears as a job and cancels', () async {
    final database = AppDatabase.test(NativeDatabase.memory());
    addTearDown(database.close);
    final now = DateTime(2026, 12, 15, 9, 41);
    await database
        .into(database.syncRuns)
        .insert(
          SyncRunsCompanion.insert(
            id: 'run-1',
            pairId: 'pair-1',
            status: const drift.Value('running'),
            startedAt: now.millisecondsSinceEpoch,
          ),
        );

    final runner = _FakeFolderRunner()..running.add('pair-1');
    final pair = SyncPair(
      id: 'pair-1',
      repositoryId: 'repo-1',
      name: 'Documents mirror',
      createdAt: now,
      updatedAt: now,
    );
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        folderSyncRunnerProvider.overrideWithValue(runner),
        syncPairServiceProvider.overrideWithValue(_FakePairService([pair])),
      ],
    );
    addTearDown(container.dispose);
    // The shell mounts after startup has created the database.
    container.read(appDatabaseProvider);
    container.listen(activityJobsProvider, (_, _) {});

    List<ActivityJob> jobs = const [];
    for (var i = 0; i < 50 && jobs.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      jobs = container.read(activityJobsProvider);
    }

    expect(jobs, hasLength(1));
    final job = jobs.single;
    expect(job.id, 'folder-sync-pair-1');
    expect(job.title, 'Documents mirror');
    expect(job.icon, 'arrow-left-right');
    expect(job.role, ToneRole.violet);

    await job.onCancel!();
    expect(runner.cancels, 1);
  });

  testWidgets('N1 pill truncates the title but keeps the percentage and +N', (
    tester,
  ) async {
    final jobs = [
      _job(
        'one',
        fraction: 0.42,
        title: 'Restoring a very long folder name that will be truncated',
      ),
      _job('two', fraction: 0.18, title: 'Backing up MacBook Pro'),
      _job('three', title: 'Cleanup · Work files', queued: true),
    ];
    var tapped = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.dark,
        ),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 342,
              child: ActivityPill(
                key: activityPillKey,
                jobs: jobs,
                onTap: () => tapped++,
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.text(' · 42%'), findsOneWidget);
    expect(find.text('+2'), findsOneWidget);
    final title = tester.widget<Text>(
      find.text('Restoring a very long folder name that will be truncated'),
    );
    expect(title.overflow, TextOverflow.ellipsis);
    expect(tester.getSize(find.byKey(activityPillKey)).height, 58);

    await tester.tap(find.byKey(activityPillKey));
    expect(tapped, 1);
  });

  testWidgets(
    'N1+ list offers pause, cancel and Open Activity without a scrim',
    (tester) async {
      var paused = 0;
      var cancelled = 0;
      var opened = 0;
      final jobs = [
        _job(
          'one',
          fraction: 0.42,
          onPause: () async => paused++,
          onCancel: () async => cancelled++,
        ),
        _job('two', title: 'Cleanup · Work files', queued: true),
      ];

      await tester.pumpWidget(
        MaterialApp(
          theme: AppThemeBuilder.build(
            preset: AppThemeCatalog.presets.first,
            brightness: Brightness.dark,
          ),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 358,
                child: ActivityListPanel(
                  jobs: jobs,
                  onOpenActivity: () => opened++,
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.text('Activity'), findsOneWidget);
      expect(find.text('PAUSE ALL'), findsOneWidget);
      expect(find.text('Restoring'), findsNothing);
      expect(find.text('Backing up MacBook Pro'), findsOneWidget);
      expect(find.text('Cleanup · Work files'), findsOneWidget);

      await tester.tap(find.byTooltip('Pause Backing up MacBook Pro'));
      await tester.pump();
      expect(paused, 1);

      await tester.tap(find.byTooltip('Cancel Backing up MacBook Pro'));
      await tester.pump();
      expect(cancelled, 1);

      await tester.tap(find.text('Open Activity'));
      expect(opened, 1);
    },
  );
}
