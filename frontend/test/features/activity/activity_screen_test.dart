import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/theme/app_tokens.dart';
import 'package:syncter/src/core/widgets/app_icons.dart';
import 'package:syncter/src/core/widgets/tone/tone_button.dart';
import 'package:syncter/src/core/widgets/tone/tone_card.dart';
import 'package:syncter/src/core/widgets/tone/tone_tap_target.dart';
import 'package:syncter/src/core/widgets/tone/tone_tokens.dart';
import 'package:syncter/src/features/activity/application/activity_jobs.dart';
import 'package:syncter/src/features/activity/application/activity_sidebar_data.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/dashboard/domain/snapshot_summary.dart';
import 'package:syncter/src/features/dashboard/presentation/activity_screen.dart';
import 'package:syncter/src/features/sync/domain/sync_types.dart';

import '../../support/text_fit.dart';

const _repository = RepositoryConfig(
  id: 'local-repository',
  name: 'Personal archive',
  path: '/home/alex/Backups',
);

Future<void> _pump(
  WidgetTester tester,
  ProviderContainer container, {
  Size size = const Size(390, 844),
  double textScale = 1,
  bool reduceMotion = false,
  bool settle = true,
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
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            disableAnimations: reduceMotion,
          ),
          child: child!,
        ),
        home: const ActivityScreen(repository: _repository),
      ),
    ),
  );
  await tester.pump();
  if (settle) await tester.pump(const Duration(milliseconds: 100));
}

/// Opacity of the list fade that holds the row with [text].
double _listOpacity(WidgetTester tester, String text) {
  final fade = find
      .ancestor(of: find.text(text), matching: find.byType(ToneListFade))
      .first;
  return tester
      .widget<Opacity>(
        find.descendant(of: fade, matching: find.byType(Opacity)).first,
      )
      .opacity;
}

ProviderContainer _containerWithRunningAndQueued() {
  final container = ProviderContainer(
    overrides: [
      activityFeedProvider(_repository)
          .overrideWith((ref) async => const <ActivityFeedItem>[]),
    ],
  );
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
  return container;
}

void main() {
  setUpAll(loadToneTestFonts);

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
    // Draws Retry 30 px high on phone; the touch area stays 44 px.
    final retryTarget = find.ancestor(
      of: find.text('RETRY'),
      matching: find.byType(ToneTapTarget),
    );
    expect(tester.getSize(retryTarget), const Size(96, 30));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a failed recovery offers no Retry, which starts a backup', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [
        activityFeedProvider(_repository).overrideWith(
          (ref) async => [
            ActivityFeedItem(
              id: 'restore-failed',
              kind: ActivityKind.recovery,
              title: 'Recovery failed',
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

    expect(find.text('Recovery failed'), findsNWidgets(2));
    expect(find.text('RETRY'), findsNothing);
  });

  testWidgets('desktop sidebar shows Size, Saved and Backup settings', (
    tester,
  ) async {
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
  });

  testWidgets('empty activity shows the centred Back up now button with icon', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [
        activityFeedProvider(_repository).overrideWith((ref) async => []),
      ],
    );
    addTearDown(container.dispose);

    await _pump(tester, container);

    expect(find.text('No activity yet'), findsOneWidget);
    expect(find.text('BACK UP NOW'), findsOneWidget);
    final button = find.byType(ToneButton);
    expect(button, findsOneWidget);
    final icon = find.descendant(of: button, matching: find.byType(QuietGlyph));
    expect(icon, findsOneWidget);
    final buttonCenter = tester.getCenter(button);
    final groupLeft = tester.getTopLeft(icon).dx;
    final groupRight = tester.getTopRight(find.text('BACK UP NOW')).dx;
    expect((buttonCenter.dx - (groupLeft + groupRight) / 2).abs(), lessThan(4));
    expect(tester.takeException(), isNull);
  });

  testWidgets('has no cut-off labels at 320 px with 1.3x text', (tester) async {
    final container = ProviderContainer(
      overrides: [
        activityFeedProvider(_repository).overrideWith(
          (ref) async => [
            ActivityFeedItem(
              id: 'backup-1',
              kind: ActivityKind.backup,
              title: 'Cleanup completed successfully',
              detail: 'Automatic',
              time: DateTime(2026, 12, 15, 9, 41),
              snapshotId: 'snapshot-1',
            ),
            ActivityFeedItem(
              id: 'sync-1',
              kind: ActivityKind.sync,
              title: 'Backup failed',
              detail: 'After files changed',
              time: DateTime(2026, 12, 14, 9, 41),
              bad: true,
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
            id: 'restore',
            role: ToneRole.teal,
            icon: 'rotate-ccw',
            title: 'Restoring Photos',
            subtitle: '1,204 of 2,870 files · 4 min left',
            fraction: 0.42,
            onPause: () async {},
            onCancel: () async {},
          ),
        );
    container
        .read(activityJobsProvider.notifier)
        .register(
          ActivityJob(
            id: 'backup-running',
            role: ToneRole.device,
            icon: 'hard-drive-upload',
            title: 'Backing up MacBook Pro',
            subtitle: '214 of 1,180 files · 6 min left',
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

    await _pump(tester, container, size: const Size(320, 640), textScale: 1.3);

    expect(tester.takeException(), isNull);
    expectNoEllipsizedText(tester, context: 'activity 320/1.3x');
  });

  testWidgets('the also-running list fades in once with its rows together', (
    tester,
  ) async {
    final container = _containerWithRunningAndQueued();
    addTearDown(container.dispose);

    await _pump(tester, container, settle: false);
    expect(_listOpacity(tester, 'Cleanup · Work files'), closeTo(0, 0.01));

    await tester.pump(AppMotion.standard);
    expect(_listOpacity(tester, 'Cleanup · Work files'), closeTo(1, 0.01));
  });

  testWidgets('the also-running list shows at once with reduced motion', (
    tester,
  ) async {
    final container = _containerWithRunningAndQueued();
    addTearDown(container.dispose);

    await _pump(tester, container, reduceMotion: true, settle: false);
    expect(_listOpacity(tester, 'Cleanup · Work files'), 1);
  });
}
