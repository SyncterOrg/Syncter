import 'package:animations/animations.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/theme/app_tokens.dart';
import 'package:syncter/src/core/widgets/tone/tone_button.dart';
import 'package:syncter/src/core/widgets/tone/tone_illustration.dart';
import 'package:syncter/src/features/backup/application/backup_plan_provider.dart';
import 'package:syncter/src/features/backup/application/backup_queue_controller.dart';
import 'package:syncter/src/features/dashboard/application/recent_files_controller.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/dashboard/domain/snapshot_summary.dart';
import 'package:syncter/src/features/dashboard/presentation/dashboard_screen.dart';
import 'package:syncter/src/features/dashboard/presentation/activity_screen.dart'
    show ActivityFeedItem, activityFeedProvider;
import 'package:syncter/src/features/sync/data/device_conditions.dart';
import 'package:syncter/src/features/sync/domain/sync_types.dart';

import '../../../support/text_fit.dart';

const _repository = RepositoryConfig(
  id: 'local-repository',
  name: 'MacBook Pro',
  path: '/Users/maa/Backups',
);

const _stats = DashboardStats(
  totalSnapshots: 2,
  totalSizeBytes: 4402341478,
  daysSinceLastBackup: 0,
  totalFileCount: 2870,
  compressionSpaceSaving: 68,
  statsLoaded: true,
);

class _FakeQueue extends BackupQueueController {
  _FakeQueue(this.initial);

  final BackupQueueState initial;
  final enqueued = <BackupRequest>[];
  final resumed = <String>[];
  final cancelled = <String>[];
  final paused = <String>[];

  @override
  BackupQueueState build() => initial;

  @override
  Future<String> enqueue(
    BackupRequest request, {
    required RepositoryConfig repository,
  }) async {
    enqueued.add(request);
    return 'new-job';
  }

  @override
  void pause(String jobId) => paused.add(jobId);

  @override
  void resume(String jobId) => resumed.add(jobId);

  @override
  void cancel(String jobId) => cancelled.add(jobId);
}

class _Conditions implements DeviceConditions {
  _Conditions(this.reason);

  final String? reason;

  @override
  Future<String?> blockedReason({
    required bool batteryAware,
    required bool chargingOnly,
    required NetworkConstraint network,
  }) async => reason;
}

BackupQueueJob _job({
  required BackupQueueJobStatus status,
  BackupRequest? request,
  BackupProgress progress = const BackupProgress(),
  bool paused = false,
}) {
  return BackupQueueJob(
    id: 'job-1',
    repository: _repository,
    request:
        request ??
        const BackupRequest(
          sources: ['/Users/me/Documents'],
          backupId: 'test-password',
          dryRun: true,
          tags: ['work'],
        ),
    status: status,
    progress: progress,
    paused: paused,
    createdAt: DateTime(2026, 12, 15, 9, 41),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await loadToneTestFonts();
  });
  late AppDatabase database;

  setUp(() {
    database = AppDatabase.test(NativeDatabase.memory());
  });

  tearDown(() async {
    await database.close();
  });

  Future<void> pump(
    WidgetTester tester, {
    required _FakeQueue queue,
    Size size = const Size(390, 1200),
    bool statsFail = false,
    bool repositoriesFail = false,
    String? pausedReason,
    SyncPolicy policy = const SyncPolicy(),
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        repositoriesProvider.overrideWith((ref) async {
          if (repositoriesFail) throw Exception('service unreachable');
          return const [_repository];
        }),
        storedSelectedRepositoryIdProvider.overrideWith(
          (ref) async => _repository.id,
        ),
        repositoryStatsProvider(_repository).overrideWith((ref) async {
          if (statsFail) throw Exception('stats unavailable');
          return _stats;
        }),
        repositorySnapshotsProvider(_repository)
            .overrideWith((ref) async => const <SnapshotSummary>[]),
        recentFilesProvider(_repository).overrideWith((ref) async => const []),
        activityFeedProvider(_repository)
            .overrideWith((ref) async => const <ActivityFeedItem>[]),
        backupQueueControllerProvider.overrideWith(() => queue),
        backupPolicyProvider(_repository.id)
            .overrideWith((ref) async => policy),
        deviceConditionsProvider.overrideWithValue(_Conditions(pausedReason)),
      ],
    );
    addTearDown(container.dispose);
    container.read(selectedRepositoryIdProvider.notifier).set(_repository.id);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Builder(builder: (_) => const DashboardScreen(embedded: true)),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
  }

  testWidgets('failed card Retry re-runs the backup with the same options', (
    tester,
  ) async {
    final queue = _FakeQueue(
      BackupQueueState(
        jobs: [
          _job(
            status: BackupQueueJobStatus.failed,
            request: const BackupRequest(
              sources: ['/Users/me/Documents', '/Users/me/Pictures'],
              backupId: 'test-password',
              dryRun: true,
              tags: ['work', 'photos'],
              excludePatterns: ['**/*.tmp'],
              compression: 'max',
            ),
          ),
        ],
      ),
    );
    await pump(tester, queue: queue);

    expect(find.text('BACKUP FAILED'), findsOneWidget);
    await tester.ensureVisible(find.text('RETRY'));
    await tester.tap(find.text('RETRY'));
    await tester.pump();

    expect(queue.enqueued, hasLength(1));
    expect(queue.enqueued.single.sources, [
      '/Users/me/Documents',
      '/Users/me/Pictures',
    ]);
    expect(queue.enqueued.single.dryRun, isTrue);
    expect(queue.enqueued.single.tags, ['work', 'photos']);
    expect(queue.enqueued.single.excludePatterns, ['**/*.tmp']);
    expect(queue.enqueued.single.compression, 'max');
    expect(queue.enqueued.single.backupId, 'test-password');
  });

  testWidgets('paused backup shows Resume and Cancel on card and row', (
    tester,
  ) async {
    final queue = _FakeQueue(
      BackupQueueState(
        jobs: [
          _job(
            status: BackupQueueJobStatus.cancelled,
            paused: true,
            progress: const BackupProgress(
              percentDone: 0.3,
              totalFiles: 100,
              filesDone: 30,
            ),
          ),
        ],
      ),
    );
    await pump(tester, queue: queue);

    expect(find.text('Backup paused\nMacBook Pro'), findsOneWidget);
    expect(find.text('This device · paused'), findsOneWidget);
    expect(find.text('RESUME'), findsOneWidget);
    expect(find.text('CANCEL'), findsOneWidget);

    await tester.ensureVisible(find.text('RESUME'));
    await tester.tap(find.text('RESUME'));
    await tester.pump();
    expect(queue.resumed, ['job-1']);

    await tester.tap(find.byTooltip('Resume backup'));
    await tester.pump();
    expect(queue.resumed, ['job-1', 'job-1']);

    await tester.tap(find.byTooltip('Cancel backup'));
    await tester.pump();
    expect(queue.cancelled, ['job-1']);
  });

  testWidgets('failed and paused card titles stay two lines at 390 px', (
    tester,
  ) async {
    final failedQueue = _FakeQueue(
      BackupQueueState(jobs: [_job(status: BackupQueueJobStatus.failed)]),
    );
    await pump(tester, queue: failedQueue);
    final failedTitle = tester.renderObject<RenderParagraph>(
      find.text('Back up again to\nretry this run'),
    );
    expect(failedTitle.didExceedMaxLines, isFalse);
    expect(
      tester
          .widget<Text>(find.text('Back up again to\nretry this run'))
          .maxLines,
      2,
    );

    final pausedQueue = _FakeQueue(const BackupQueueState());
    await pump(
      tester,
      queue: pausedQueue,
      pausedReason: 'battery below 20%',
      policy: const SyncPolicy(batteryAware: true, mode: SyncMode.backup),
    );
    final pausedTitle = tester.renderObject<RenderParagraph>(
      find.text('Backups paused\non battery'),
    );
    expect(pausedTitle.didExceedMaxLines, isFalse);
    expect(
      tester.widget<Text>(find.text('Backups paused\non battery')).maxLines,
      2,
    );
  });

  testWidgets("Couldn't load backups uses the offline art", (tester) async {
    await pump(
      tester,
      queue: _FakeQueue(const BackupQueueState()),
      repositoriesFail: true,
    );

    expect(find.text("Couldn't load backups"), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is ToneIllustration &&
            widget.subject == ToneIllustrationSubject.offline,
      ),
      findsOneWidget,
    );
  });

  testWidgets('Recover and Back up buttons are 150 px wide', (
    tester,
  ) async {
    await pump(
      tester,
      queue: _FakeQueue(const BackupQueueState()),
      size: const Size(1440, 900),
    );

    final recover = find.byWidgetPredicate(
      (widget) => widget is ToneButton && widget.label == 'Recover',
    );
    final backUp = find.byWidgetPredicate(
      (widget) => widget is ToneButton && widget.label == 'Back up',
    );
    expect(recover, findsOneWidget);
    expect(backUp, findsOneWidget);
    expect(tester.getSize(recover).width, 150);
    expect(tester.getSize(backUp).width, 150);
  });

  testWidgets('a backup card opens its detail with the container transform', (
    tester,
  ) async {
    await pump(tester, queue: _FakeQueue(const BackupQueueState()));

    expect(find.byType(OpenContainer<void>), findsOneWidget);
    final card = tester.widget<OpenContainer<void>>(
      find.byType(OpenContainer<void>),
    );
    expect(card.transitionDuration, AppMotion.page);
  });
}
