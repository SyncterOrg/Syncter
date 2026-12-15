import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_tokens.dart';
import 'package:syncter/src/features/activity/application/activity_jobs.dart';
import 'package:syncter/src/features/activity/application/activity_sidebar_data.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/dashboard/domain/snapshot_summary.dart';
import 'package:syncter/src/features/dashboard/presentation/activity_screen.dart';
import 'package:syncter/src/features/sync/domain/sync_types.dart';

const _repository = RepositoryConfig(
  id: 'local-repository',
  name: 'Personal archive',
  path: '/home/alex/Backups',
  password: 'test-password',
);

Future<void> _pump(
  WidgetTester tester,
  ProviderContainer container, {
  Size size = const Size(390, 844),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.dark,
        ),
        home: const ActivityScreen(repository: _repository),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  testWidgets('running and queued jobs sit above history', (tester) async {
    final container = ProviderContainer(
      overrides: [
        activityFeedProvider(_repository).overrideWith(
          (ref) async => [
            ActivityFeedItem(
              id: 'backup-1',
              kind: ActivityKind.backup,
              title: 'Backup succeeded',
              detail: 'Scheduled',
              time: DateTime(2026, 12, 15, 9, 41),
              snapshotId: 'snapshot-1',
            ),
          ],
        ),
      ],
    );
    addTearDown(container.dispose);
    container
        .read(activityJobsProvider.notifier)
        .register(
          ActivityJob(
            id: 'backup-running',
            role: ToneRole.device,
            icon: 'hard-drive-upload',
            title: 'Backing up MacBook Pro',
            subtitle: '214 of 1,180 files',
            fraction: 0.18,
            onCancel: () async {},
          ),
        );
    container
        .read(activityJobsProvider.notifier)
        .register(
          ActivityJob(
            id: 'cleanup-queued',
            role: ToneRole.amber,
            icon: 'brush-cleaning',
            title: 'Cleanup · Work files',
            subtitle: 'Queued · starts after the backup',
            queued: true,
            onCancel: () async {},
          ),
        );

    await _pump(tester, container);

    expect(find.text('Backing up MacBook Pro'), findsOneWidget);
    expect(find.text('ALSO RUNNING'), findsOneWidget);
    expect(find.text('Cleanup · Work files'), findsOneWidget);
    expect(find.text('HISTORY'), findsOneWidget);
    expect(find.text('Backup succeeded'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a failed job leads with the rose card and Retry', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [
        activityFeedProvider(_repository).overrideWith(
          (ref) async => [
            ActivityFeedItem(
              id: 'backup-failed',
              kind: ActivityKind.backup,
              title: 'Backup failed',
              detail: 'Stopped before it finished.',
              time: DateTime(2026, 12, 15, 9, 41),
              bad: true,
            ),
          ],
        ),
      ],
    );
    addTearDown(container.dispose);

    await _pump(tester, container);

    expect(find.text('Backup failed'), findsNWidgets(2));
    expect(find.text('RETRY'), findsOneWidget);
    expect(find.text('HISTORY'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'desktop sidebar shows Size, Saved and Backup settings (DK-S-23)',
    (tester) async {
      final container = ProviderContainer(
        overrides: [
          activityFeedProvider(_repository).overrideWith(
            (ref) async => [
              ActivityFeedItem(
                id: 'backup-1',
                kind: ActivityKind.backup,
                title: 'Backup succeeded',
                detail: 'Scheduled',
                time: DateTime(2026, 12, 15, 9, 41),
                snapshotId: 'snapshot-1',
              ),
            ],
          ),
          repositoryStatsProvider(_repository).overrideWith(
            (ref) async => const DashboardStats(
              totalSnapshots: 12,
              totalSizeBytes: 26413932544,
              daysSinceLastBackup: 0,
              compressionSpaceSaving: 68,
              statsLoaded: true,
            ),
          ),
          repositoryPolicyProvider(_repository.id).overrideWith(
            (ref) async => const SyncPolicy(
              trigger: SyncTrigger.scheduled,
              cronExpression: '@daily',
              network: NetworkConstraint.wifiOnly,
              retention: RetentionPolicy(autoCleanup: true),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      await _pump(tester, container, size: const Size(1440, 900));

      expect(find.text('Size'), findsOneWidget);
      expect(find.text('Saved'), findsOneWidget);
      expect(find.text('68%'), findsOneWidget);
      expect(find.text('BACKUP SETTINGS'), findsOneWidget);
      expect(find.text('Schedule'), findsOneWidget);
      expect(find.text('Daily'), findsOneWidget);
      expect(find.text('Network'), findsOneWidget);
      expect(find.text('Wi-Fi only'), findsOneWidget);
      expect(find.text('Cleanup'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
