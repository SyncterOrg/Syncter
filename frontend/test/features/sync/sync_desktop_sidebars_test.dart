import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart' hide SyncJob;
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/features/backup/application/backup_plan_provider.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/dashboard/domain/snapshot_summary.dart';
import 'package:syncter/src/features/dashboard/presentation/activity_screen.dart';
import 'package:syncter/src/features/folder_sync/data/sync_pair_service.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_endpoint.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_enums.dart' as fs;
import 'package:syncter/src/features/folder_sync/domain/sync_pair.dart';
import 'package:syncter/src/features/folder_sync/presentation/folder_sync_screen.dart';
import 'package:syncter/src/features/sync/data/mirrored_repository_sync_service.dart';
import 'package:syncter/src/features/sync/data/synced_settings_sync_service.dart';
import 'package:syncter/src/features/sync/domain/sync_types.dart';
import 'package:syncter/src/features/sync/presentation/sync_activity_section.dart';
import 'package:syncter/src/features/sync/presentation/sync_conflicts_screen.dart';
import 'package:syncter/src/features/sync/presentation/sync_home_screen.dart';
import 'package:syncter/src/features/sync/presentation/sync_settings_screen.dart';

const _repository = RepositoryConfig(
  id: 'repo-1',
  name: 'Work files',
  path: '/backup/workfiles',
  password: 'test-password',
);

ThemeData _theme() => AppThemeBuilder.build(
  preset: AppThemeCatalog.presets.first,
  brightness: Brightness.dark,
);

ActivityFeedItem _feedItem() => ActivityFeedItem(
  id: 'backup-1',
  kind: ActivityKind.backup,
  title: 'Backup succeeded',
  detail: 'Scheduled',
  time: DateTime.now().subtract(const Duration(hours: 3)),
  snapshotId: 'snapshot-1',
);

DashboardStats _stats() => const DashboardStats(
  totalSnapshots: 12,
  totalSizeBytes: 26413932544,
  daysSinceLastBackup: 0,
  compressionSpaceSaving: 68,
  statsLoaded: true,
);

SyncPolicy _policy() => const SyncPolicy(
  trigger: SyncTrigger.scheduled,
  cronExpression: '@daily',
  network: NetworkConstraint.wifiOnly,
  retention: RetentionPolicy(autoCleanup: true, keepDaily: 30),
);

SyncJob _job() => SyncJob(
  id: 'job-1',
  repositoryId: _repository.id,
  syncMode: SyncMode.twoWay,
  triggerType: 'onFileChange',
  status: SyncJobStatus.active,
  progress: 0.62,
);

SyncPair _pair() => SyncPair(
  id: 'pair-1',
  repositoryId: _repository.id,
  name: 'Documents mirror',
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
  mode: fs.SyncMode.copy,
  createdAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
);

MirroredRepositoryConflict _conflict() => const MirroredRepositoryConflict(
  id: 'conflict-1',
  provider: 'Cloudflare R2',
  remoteName: 'workfiles',
  localRepository: RepositoryConfig(
    id: 'local-repo',
    name: 'Work files',
    path: 'workfiles',
    password: '',
    type: 'cloud',
  ),
  serverRepository: RepositoryConfig(
    id: 'server-repo',
    name: 'Work files',
    path: 'workfiles',
    password: '',
    type: 'cloud',
  ),
  serverVersion: 7,
  updatedAt: 1765703520,
);

class _NoopSettings implements SyncedSettingsSyncService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _pumpAtSize(
  WidgetTester tester,
  ProviderContainer container,
  Widget home,
  Size size,
) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(theme: _theme(), home: home),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

Future<void> _waitFor(
  WidgetTester tester,
  bool Function() condition, {
  int tries = 200,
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
  testWidgets('DK-S-24 Sync home has Activity and Folder sync sidebars', (
    tester,
  ) async {
    final database = AppDatabase.test(NativeDatabase.memory());
    final pairs = SyncPairService(database);
    addTearDown(database.close);
    await tester.runAsync(() => pairs.save(_pair()));
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        syncPairServiceProvider.overrideWithValue(pairs),
        totalSyncConflictCountProvider.overrideWith((ref) async => 1),
        activityFeedProvider(_repository)
            .overrideWith((ref) async => [_feedItem()]),
        repositoryStatsProvider(_repository)
            .overrideWith((ref) async => _stats()),
        backupPolicyProvider(_repository.id)
            .overrideWith((ref) async => _policy()),
        syncJobHistoryProvider.overrideWith((ref) async => [_job()]),
      ],
    );
    addTearDown(container.dispose);

    for (final size in const [Size(1440, 900), Size(1100, 800)]) {
      await _pumpAtSize(
        tester,
        container,
        const SyncHomeScreen(repository: _repository),
        size,
      );
      await _waitFor(
        tester,
        () => find.text('Documents mirror').evaluate().isNotEmpty,
      );

      expect(find.text('Sync'), findsOneWidget);
      expect(find.text('Two-way · File change'), findsOneWidget);
      expect(find.text('Backup succeeded'), findsOneWidget);
      expect(find.text('ACTIVITY'), findsOneWidget);
      expect(find.text('FOLDER SYNC'), findsOneWidget);
      expect(find.text('Documents mirror'), findsOneWidget);
      expect(find.text('~/Documents → workfiles/documents'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('DK-S-25 Folder sync has Activity and Backup settings sidebars', (
    tester,
  ) async {
    final database = AppDatabase.test(NativeDatabase.memory());
    final pairs = SyncPairService(database);
    addTearDown(database.close);
    await tester.runAsync(() => pairs.save(_pair()));
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        syncPairServiceProvider.overrideWithValue(pairs),
        activityFeedProvider(_repository)
            .overrideWith((ref) async => [_feedItem()]),
        repositoryStatsProvider(_repository)
            .overrideWith((ref) async => _stats()),
        backupPolicyProvider(_repository.id)
            .overrideWith((ref) async => _policy()),
        syncJobHistoryProvider.overrideWith((ref) async => [_job()]),
      ],
    );
    addTearDown(container.dispose);

    for (final size in const [Size(1440, 900), Size(1100, 800)]) {
      await _pumpAtSize(
        tester,
        container,
        const FolderSyncScreen(repository: _repository),
        size,
      );
      await _waitFor(
        tester,
        () =>
            find.text('ACTIVITY').evaluate().isNotEmpty &&
            find.text('Two-way · File change').evaluate().isNotEmpty &&
            find.text('SYNC ACTIVITY').evaluate().isNotEmpty,
      );
      expect(find.text('Folder sync'), findsOneWidget);
      expect(find.text('New pair'), findsOneWidget);
      expect(find.text('SYNC ACTIVITY'), findsOneWidget);
      expect(find.text('Two-way · File change'), findsOneWidget);
      expect(find.text('ACTIVITY'), findsOneWidget);
      expect(find.text('BACKUP SETTINGS'), findsOneWidget);
      expect(find.text('Schedule'), findsOneWidget);
      expect(find.text('Network'), findsOneWidget);
      expect(find.text('Cleanup'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets(
    'DK-S-29 Sync activity has Activity and Backup settings sidebars',
    (tester) async {
      final container = ProviderContainer(
        overrides: [
          selectedRepositoryProvider.overrideWithValue(
            const AsyncValue.data(_repository),
          ),
          activityFeedProvider(_repository)
              .overrideWith((ref) async => [_feedItem()]),
          repositoryStatsProvider(_repository)
              .overrideWith((ref) async => _stats()),
          backupPolicyProvider(_repository.id)
              .overrideWith((ref) async => _policy()),
          syncJobHistoryProvider.overrideWith((ref) async => [_job()]),
        ],
      );
      addTearDown(container.dispose);

      for (final size in const [Size(1440, 900), Size(1100, 800)]) {
        await _pumpAtSize(tester, container, const SyncSettingsScreen(), size);
        await _waitFor(
          tester,
          () => find.text('ACTIVITY').evaluate().isNotEmpty,
        );
        await _waitFor(
          tester,
          () => find.text('RECENT JOBS').evaluate().isNotEmpty,
        );
        await _waitFor(
          tester,
          () => find.text('Schedule').evaluate().isNotEmpty,
        );
        expect(find.text('RECENT JOBS'), findsOneWidget);
        expect(find.text('Two-way · File change'), findsOneWidget);
        expect(find.text('Versions'), findsOneWidget);
        expect(find.text('Last backup'), findsOneWidget);
        expect(find.text('Size'), findsOneWidget);
        expect(find.text('Saved'), findsOneWidget);
        expect(find.text('68%'), findsOneWidget);
        expect(find.text('ACTIVITY'), findsOneWidget);
        expect(find.text('BACKUP SETTINGS'), findsOneWidget);
        expect(find.text('Schedule'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 100));
    },
  );

  testWidgets(
    'DK-S-30 Sync conflicts has Activity and Backup settings sidebars',
    (tester) async {
      final container = ProviderContainer(
        overrides: [
          selectedRepositoryProvider.overrideWithValue(
            const AsyncValue.data(_repository),
          ),
          mirroredRepositoryConflictsProvider.overrideWith(
            (ref) async => [_conflict()],
          ),
          mirroredRepositoryConflictCountProvider.overrideWith(
            (ref) async => 1,
          ),
          syncedSettingsSyncServiceProvider.overrideWithValue(_NoopSettings()),
          syncedSettingsConflictsProvider.overrideWith(
            (ref) async => const <SyncedSettingsConflict>[],
          ),
          syncedSettingsConflictCountProvider.overrideWith((ref) async => 0),
          activityFeedProvider(_repository)
              .overrideWith((ref) async => [_feedItem()]),
          repositoryStatsProvider(_repository)
              .overrideWith((ref) async => _stats()),
          backupPolicyProvider(_repository.id)
              .overrideWith((ref) async => _policy()),
          syncJobHistoryProvider.overrideWith((ref) async => [_job()]),
        ],
      );
      addTearDown(container.dispose);

      for (final size in const [Size(1440, 900), Size(1100, 800)]) {
        await _pumpAtSize(tester, container, const SyncConflictsScreen(), size);
        await _waitFor(
          tester,
          () =>
              find.text('ACTIVITY').evaluate().isNotEmpty &&
              find.text('Schedule').evaluate().isNotEmpty,
        );
        expect(find.text('Sync conflicts'), findsOneWidget);
        expect(find.text('Use this device'), findsWidgets);
        expect(find.text('ACTIVITY'), findsOneWidget);
        expect(find.text('BACKUP SETTINGS'), findsOneWidget);
        expect(find.text('Schedule'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 100));
    },
  );
}
