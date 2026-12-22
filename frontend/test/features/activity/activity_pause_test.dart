import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/ffi/transfer_journal.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_glow_card.dart';
import 'package:syncter/src/core/widgets/tone/tone_progress.dart';
import 'package:syncter/src/core/widgets/tone/tone_tokens.dart';
import 'package:syncter/src/features/activity/application/activity_jobs.dart';
import 'package:syncter/src/features/activity/presentation/activity_widgets.dart';
import 'package:syncter/src/features/backup/application/backup_queue_controller.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/application/snapshot_version_controller.dart';
import 'package:syncter/src/features/dashboard/domain/extract_progress.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/dashboard/presentation/activity_screen.dart';
import 'package:syncter/src/features/restore/application/restore_controller.dart';

import '../../support/text_fit.dart';

const _repo = RepositoryConfig(
  id: 'repo-photos',
  name: 'Photos',
  path: '/backups/photos',
);

ThemeData _theme() => AppThemeBuilder.build(
  preset: AppThemeCatalog.presets.first,
  brightness: Brightness.dark,
);

ActivityJob _job(
  String id, {
  required String title,
  bool paused = false,
  Future<void> Function()? onPause,
  Future<void> Function()? onResume,
  Future<void> Function()? onCancel,
  double? fraction,
  bool queued = false,
  ToneRole role = ToneRole.teal,
  String icon = 'rotate-ccw',
}) => ActivityJob(
  id: id,
  role: role,
  icon: icon,
  title: title,
  subtitle: '1,204 of 2,870 files',
  fraction: fraction,
  queued: queued,
  paused: paused,
  onPause: onPause,
  onResume: onResume,
  onCancel: onCancel,
);

class _FakeBackupQueue extends BackupQueueController {
  _FakeBackupQueue(this.initial, this.calls);

  final BackupQueueState initial;
  final List<String> calls;

  @override
  BackupQueueState build() => initial;

  @override
  void pause(String jobId) => calls.add('pause:$jobId');

  @override
  void resume(String jobId) => calls.add('resume:$jobId');

  @override
  void cancel(String jobId) => calls.add('cancel:$jobId');
}

class _LoadingRestore extends RestoreController {
  @override
  Future<void> build() => Completer<void>().future;
}

class _FakeExtractProgress extends ExtractProgressController {
  _FakeExtractProgress(this.progress);

  final ExtractProgress progress;

  @override
  ExtractProgress build() => progress;
}

BackupQueueJob _backupJob({
  required String id,
  required BackupQueueJobStatus status,
  bool paused = false,
}) => BackupQueueJob(
  id: id,
  repository: _repo,
  request: const BackupRequest(sources: ['/Users/me/Photos'], backupId: 'pw'),
  status: status,
  createdAt: DateTime(2026, 12, 15, 9),
  paused: paused,
  progress: const BackupProgress(
    percentDone: 0.18,
    totalFiles: 10,
    filesDone: 2,
  ),
);

void main() {
  setUpAll(loadToneTestFonts);

  testWidgets('job pill shows Paused for a paused job instead of a percentage', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: _theme(),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 342,
              child: ActivityPill(
                jobs: [
                  _job(
                    'restore',
                    title: 'Restoring Photos',
                    paused: true,
                    fraction: 0.42,
                  ),
                ],
                onTap: () {},
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.text(' · Paused'), findsOneWidget);
    expect(find.text(' · 42%'), findsNothing);
    expect(find.text('Restoring Photos'), findsOneWidget);
  });

  testWidgets('job list shows Paused with Resume and Cancel; actions are busy '
      'and ignore a second tap', (tester) async {
    final resume = Completer<void>();
    final cancel = Completer<void>();
    var resumeCalls = 0;
    var cancelCalls = 0;
    final job = _job(
      'restore',
      title: 'Restoring Photos',
      paused: true,
      fraction: 0.42,
      onResume: () {
        resumeCalls++;
        return resume.future;
      },
      onCancel: () {
        cancelCalls++;
        return cancel.future;
      },
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: _theme(),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 358,
              child: ActivityListPanel(jobs: [job], onOpenActivity: () {}),
            ),
          ),
        ),
      ),
    );

    expect(find.text('Paused'), findsOneWidget);
    expect(find.text('PAUSE ALL'), findsNothing);
    final resumeButton = find.byTooltip('Resume Restoring Photos');
    expect(resumeButton, findsOneWidget);
    expect(find.byTooltip('Cancel Restoring Photos'), findsOneWidget);

    await tester.tap(resumeButton);
    await tester.pump();
    expect(resumeCalls, 1);
    expect(find.byType(ToneLoader), findsOneWidget);
    // Second tap while the action runs does nothing.
    await tester.tap(resumeButton, warnIfMissed: false);
    await tester.pump();
    expect(resumeCalls, 1);

    resume.complete();
    await tester.pump();
    await tester.pump();
    expect(find.byType(ToneLoader), findsNothing);

    await tester.tap(find.byTooltip('Cancel Restoring Photos'));
    await tester.pump();
    expect(cancelCalls, 1);
    await tester.tap(
      find.byTooltip('Cancel Restoring Photos'),
      warnIfMissed: false,
    );
    await tester.pump();
    expect(cancelCalls, 1);
    cancel.complete();
    await tester.pump();
  });

  testWidgets(
    'Pause all pauses only pausable jobs and hides when none can pause',
    (tester) async {
      final pausedIds = <String>[];
      final pauseCompleter = Completer<void>();
      final jobs = [
        _job(
          'a',
          title: 'Backing up MacBook Pro',
          role: ToneRole.device,
          icon: 'hard-drive-upload',
          onPause: () async {
            pausedIds.add('a');
            await pauseCompleter.future;
          },
          onCancel: () async {},
        ),
        _job(
          'b',
          title: 'Restoring Photos',
          onPause: () async {
            pausedIds.add('b');
          },
          onCancel: () async {},
        ),
        _job(
          'c',
          title: 'Cleanup · Work files',
          role: ToneRole.amber,
          icon: 'brush-cleaning',
          queued: true,
          onCancel: () async {},
        ),
        _job(
          'd',
          title: 'Backing up Old laptop',
          role: ToneRole.device,
          icon: 'hard-drive-upload',
          paused: true,
          onResume: () async {},
          onCancel: () async {},
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          theme: _theme(),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 358,
                child: ActivityListPanel(jobs: jobs, onOpenActivity: () {}),
              ),
            ),
          ),
        ),
      );

      expect(find.text('PAUSE ALL'), findsOneWidget);
      await tester.tap(find.text('PAUSE ALL'));
      await tester.pump();
      expect(pausedIds, ['a']);
      expect(find.byType(ToneLoader), findsOneWidget);
      await tester.tap(find.text('PAUSE ALL'), warnIfMissed: false);
      await tester.pump();
      expect(pausedIds, ['a']);
      pauseCompleter.complete();
      await tester.pump();
      await tester.pump();
      expect(pausedIds, ['a', 'b']);

      await tester.pumpWidget(
        MaterialApp(
          theme: _theme(),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 358,
                child: ActivityListPanel(
                  jobs: [jobs[2], jobs[3]],
                  onOpenActivity: () {},
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.text('PAUSE ALL'), findsNothing);
    },
  );

  testWidgets(
    'shows a running restore with Pause and Cancel; Pause is busy',
    (tester) async {
      final pauseCompleter = Completer<void>();
      var pauseCalls = 0;
      var cancelCalls = 0;
      final container = ProviderContainer(
        overrides: [
          activityFeedProvider(_repo).overrideWith((ref) async => []),
        ],
      );
      addTearDown(container.dispose);
      container
          .read(activityJobsProvider.notifier)
          .register(
            _job(
              'restore',
              title: 'Restoring Photos',
              fraction: 0.42,
              onPause: () {
                pauseCalls++;
                return pauseCompleter.future;
              },
              onCancel: () async => cancelCalls++,
            ),
          );

      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: _theme(),
            home: const ActivityScreen(repository: _repo),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('RESTORING · 42%'), findsOneWidget);
      expect(find.text('Restoring Photos'), findsOneWidget);
      expect(find.text('PAUSE'), findsOneWidget);
      expect(find.text('CANCEL'), findsOneWidget);
      expect(tester.getSize(find.byType(ToneGlowCard)), const Size(342, 278));

      await tester.tap(find.text('PAUSE'));
      await tester.pump();
      expect(pauseCalls, 1);
      expect(find.byType(ToneLoader), findsOneWidget);
      await tester.tap(find.text('PAUSE'), warnIfMissed: false);
      await tester.pump();
      expect(pauseCalls, 1);
      pauseCompleter.complete();
      await tester.pump();
      await tester.pump();
      expect(find.byType(ToneLoader), findsNothing);

      await tester.tap(find.text('CANCEL'));
      await tester.pump();
      expect(cancelCalls, 1);
    },
  );

  testWidgets('paused state shows Paused art with Resume and Cancel', (
    tester,
  ) async {
    var resumeCalls = 0;
    var cancelCalls = 0;
    final container = ProviderContainer(
      overrides: [activityFeedProvider(_repo).overrideWith((ref) async => [])],
    );
    addTearDown(container.dispose);
    container
        .read(activityJobsProvider.notifier)
        .register(
          _job(
            'restore',
            title: 'Restoring Photos',
            paused: true,
            fraction: 0.42,
            onResume: () async => resumeCalls++,
            onCancel: () async => cancelCalls++,
          ),
        );

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: _theme(),
          home: const ActivityScreen(repository: _repo),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('PAUSED'), findsOneWidget);
    expect(find.text('Restoring Photos'), findsOneWidget);
    // The paused hero keeps the progress detail, not a second "Paused".
    expect(find.text('1,204 of 2,870 files'), findsOneWidget);
    expect(find.text('Paused'), findsNothing);
    expect(find.text('Resume'.toUpperCase()), findsOneWidget);
    expect(find.text('CANCEL'), findsOneWidget);
    expect(tester.getSize(find.byType(ToneGlowCard)), const Size(342, 278));

    await tester.tap(find.text('RESUME'));
    await tester.pump();
    expect(resumeCalls, 1);
    await tester.tap(find.text('CANCEL'));
    await tester.pump();
    expect(cancelCalls, 1);
  });

  testWidgets('draws the hero card 400 x 296 in the sidebar', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [activityFeedProvider(_repo).overrideWith((ref) async => [])],
    );
    addTearDown(container.dispose);
    container
        .read(activityJobsProvider.notifier)
        .register(
          _job(
            'restore',
            title: 'Restoring Photos',
            fraction: 0.42,
            onPause: () async {},
            onCancel: () async {},
          ),
        );
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: _theme(),
          home: const ActivityScreen(repository: _repo),
        ),
      ),
    );
    await tester.pump();
    expect(tester.getSize(find.byType(ToneGlowCard)), const Size(400, 296));
  });

  test(
    'paused backups and restores map to ActivityJobs with Resume and Cancel',
    () async {
      final calls = <String>[];
      final queue = _FakeBackupQueue(
        BackupQueueState(
          jobs: [
            _backupJob(
              id: 'paused-backup',
              status: BackupQueueJobStatus.cancelled,
              paused: true,
            ),
            _backupJob(
              id: 'running-backup',
              status: BackupQueueJobStatus.archiving,
            ),
          ],
        ),
        calls,
      );
      final container = ProviderContainer(
        overrides: [
          backupQueueControllerProvider.overrideWith(() => queue),
          repositoriesProvider.overrideWith((ref) async => [_repo]),
          restorePausedProvider.overrideWithValue(
            const TransferRequest(
              id: 'restore-1',
              kind: TransferKinds.restore,
              repositoryId: 'repo-photos',
              path: '/backups/photos',
              snapshotId: 'snap-1',
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      await container.read(repositoriesProvider.future);

      final jobs = container.read(activityJobsProvider);
      final pausedBackup = jobs.firstWhere(
        (job) => job.id == 'backup-paused-backup',
      );
      expect(pausedBackup.paused, isTrue);
      expect(pausedBackup.running, isFalse);
      expect(pausedBackup.subtitle, '2 of 10 files');
      expect(pausedBackup.role, ToneRole.device);
      expect(pausedBackup.icon, 'hard-drive-upload');
      expect(pausedBackup.fraction, 0.18);
      await pausedBackup.onResume!();
      expect(calls, ['resume:paused-backup']);
      await pausedBackup.onCancel!();
      expect(calls.last, 'cancel:paused-backup');

      final running = jobs.firstWhere(
        (job) => job.id == 'backup-running-backup',
      );
      expect(running.canPause, isTrue);
      await running.onPause!();
      expect(calls.last, 'pause:running-backup');

      final pausedRestore = jobs.firstWhere((job) => job.id == 'restore');
      expect(pausedRestore.title, 'Restoring Photos');
      expect(pausedRestore.paused, isTrue);
      expect(pausedRestore.role, ToneRole.teal);
      expect(pausedRestore.icon, 'rotate-ccw');
    },
  );

  test('a paused restore keeps the progress the engine reported', () async {
    final container = ProviderContainer(
      overrides: [
        backupQueueControllerProvider.overrideWith(
          () => _FakeBackupQueue(const BackupQueueState(), []),
        ),
        repositoriesProvider.overrideWith((ref) async => [_repo]),
        restorePausedProvider.overrideWithValue(
          const TransferRequest(
            id: 'restore-3',
            kind: TransferKinds.restore,
            repositoryId: 'repo-photos',
            path: '/backups/photos',
            snapshotId: 'snap-1',
          ),
        ),
        extractProgressControllerProvider.overrideWith(
          () => _FakeExtractProgress(
            const ExtractProgress(
              filesFinished: 1204,
              filesTotal: 2870,
              bytesWritten: 2100000000,
              bytesTotal: 4100000000,
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    await container.read(repositoriesProvider.future);
    final pausedRestore = container
        .read(activityJobsProvider)
        .firstWhere((job) => job.id == 'restore');
    expect(pausedRestore.paused, isTrue);
    expect(pausedRestore.title, 'Restoring Photos');
    expect(pausedRestore.subtitle, '1204 of 2870 files');
    expect(pausedRestore.fraction, closeTo(2100000000 / 4100000000, 0.0001));
  });

  test(
    'a paused download falls back to copied bytes when no file count exists',
    () async {
      final container = ProviderContainer(
        overrides: [
          backupQueueControllerProvider.overrideWith(
            () => _FakeBackupQueue(const BackupQueueState(), []),
          ),
          repositoriesProvider.overrideWith((ref) async => [_repo]),
          restorePausedProvider.overrideWithValue(
            const TransferRequest(
              id: 'download-1',
              kind: TransferKinds.downloadArchive,
              repositoryId: 'repo-photos',
              path: '/backups/photos',
              snapshotId: 'snap-1',
            ),
          ),
          extractProgressControllerProvider.overrideWith(
            () => _FakeExtractProgress(
              const ExtractProgress(
                bytesWritten: 2254857830,
                bytesTotal: 4402341478,
              ),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      await container.read(repositoriesProvider.future);
      final pausedDownload = container
          .read(activityJobsProvider)
          .firstWhere((job) => job.id == 'restore');
      expect(pausedDownload.title, 'Downloading version archive');
      expect(pausedDownload.subtitle, '2.1 GB of 4.1 GB');
    },
  );

  test(
    'Pause shows for a files download, not for a single file or an export',
    () async {
      ProviderContainer running({bool restoring = false}) {
        final container = ProviderContainer(
          overrides: [
            backupQueueControllerProvider.overrideWith(
              () => _FakeBackupQueue(const BackupQueueState(), []),
            ),
            repositoriesProvider.overrideWith((ref) async => [_repo]),
            if (restoring)
              restoreControllerProvider.overrideWith(_LoadingRestore.new),
            extractProgressControllerProvider.overrideWith(
              () => _FakeExtractProgress(const ExtractProgress(active: true)),
            ),
          ],
        );
        addTearDown(container.dispose);
        return container;
      }

      ActivityJob job(ProviderContainer container) =>
          container.read(activityJobsProvider).single;
      addTearDown(TransferJournal.clear);

      expect(job(running()).canPause, isFalse);

      TransferJournal.begin(
        kind: TransferKinds.extractSelection,
        remote: '',
        path: '/backups/photos',
        snapshotId: 'snap-1',
      );
      expect(job(running()).canPause, isTrue);
      TransferJournal.clear();

      TransferJournal.begin(
        kind: TransferKinds.exportArchive,
        remote: '',
        path: '/backups/photos',
        snapshotId: 'snap-1',
      );
      final export = job(running(restoring: true));
      expect(export.canPause, isFalse);
      expect(export.canCancel, isTrue);
    },
  );

  test('a folder restore uses the restored folder name', () async {
    final container = ProviderContainer(
      overrides: [
        backupQueueControllerProvider.overrideWith(
          () => _FakeBackupQueue(const BackupQueueState(), []),
        ),
        repositoriesProvider.overrideWith((ref) async => [_repo]),
        restorePausedProvider.overrideWithValue(
          const TransferRequest(
            id: 'restore-2',
            kind: TransferKinds.restore,
            repositoryId: 'repo-photos',
            path: '/backups/photos',
            snapshotId: 'snap-1',
            paths: ['/photos/Documents'],
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    await container.read(repositoriesProvider.future);
    final restore = container
        .read(activityJobsProvider)
        .firstWhere((job) => job.id == 'restore');
    expect(restore.title, 'Restoring Documents');
  });

  test(
    'a paused download and a paused restore both show in Activity',
    () async {
      final container = ProviderContainer(
        overrides: [
          backupQueueControllerProvider.overrideWith(
            () => _FakeBackupQueue(const BackupQueueState(), []),
          ),
          repositoriesProvider.overrideWith((ref) async => [_repo]),
          restorePausedProvider.overrideWithValue(
            const TransferRequest(
              id: 'restore-1',
              kind: TransferKinds.restore,
              repositoryId: 'repo-photos',
              path: '/backups/photos',
              snapshotId: 'snap-1',
            ),
          ),
          extractPausedProvider.overrideWithValue(
            const TransferRequest(
              id: 'download-1',
              kind: TransferKinds.extractSelection,
              repositoryId: 'repo-photos',
              path: '/backups/photos',
              snapshotId: 'snap-1',
              paths: ['/a.txt'],
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      await container.read(repositoriesProvider.future);
      final jobs = container.read(activityJobsProvider);
      expect(
        jobs.where((job) => job.id == 'restore' && job.paused),
        hasLength(1),
      );
      expect(
        jobs.where((job) => job.id == 'extract' && job.paused),
        hasLength(1),
      );
    },
  );

  test('an export waiting to start offers Cancel only', () async {
    addTearDown(TransferJournal.clear);
    TransferJournal.begin(
      kind: TransferKinds.exportArchive,
      remote: '',
      path: '/backups/photos',
      snapshotId: 'snap-1',
      outputPath: '/tmp/out.zip',
    );
    const paused = TransferRequest(
      id: 'export-1',
      kind: TransferKinds.exportArchive,
      repositoryId: 'repo-photos',
      snapshotId: 'snap-1',
      outputPath: '/tmp/out.zip',
    );
    final container = ProviderContainer(
      overrides: [
        backupQueueControllerProvider.overrideWith(
          () => _FakeBackupQueue(const BackupQueueState(), []),
        ),
        repositoriesProvider.overrideWith((ref) async => [_repo]),
        restoreControllerProvider.overrideWith(_LoadingRestore.new),
        restorePausedProvider.overrideWithValue(null),
        extractProgressControllerProvider.overrideWith(
          () => _FakeExtractProgress(
            const ExtractProgress(
              active: true,
              filesFinished: 1,
              filesTotal: 3,
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    await container.read(repositoriesProvider.future);
    final job = container
        .read(activityJobsProvider)
        .firstWhere((job) => job.id == 'extract');
    expect(paused.kind, TransferKinds.exportArchive);
    expect(job.canPause, isFalse);
    expect(job.canCancel, isTrue);
    expect(job.title, 'Downloading version archive');
  });
}
