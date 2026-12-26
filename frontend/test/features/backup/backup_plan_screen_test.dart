import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/ffi/scheduler_transport.dart';
import 'package:syncter/src/features/backup/application/backup_queue_controller.dart';
import 'package:syncter/src/features/backup/domain/backup_plan.dart';
import 'package:syncter/src/features/account/presentation/gate_ui.dart';
import 'package:syncter/src/features/backup/presentation/backup_plan_screen.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/sync/data/sync_policy_service.dart';
import 'package:syncter/src/features/sync/domain/sync_types.dart';

import '../../support/fake_scheduler_ffi.dart';

const _repository = RepositoryConfig(
  id: 'repo-1',
  name: 'Home backup',
  path: '/Volumes/Backup',
);

class _Repositories implements RepositoryConfigService {
  @override
  Future<List<RepositoryConfig>> getRepositories() async => const [_repository];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecordingBackupQueue extends BackupQueueController {
  final requests = <BackupRequest>[];

  /// Thrown by [runAndWait] when set, to fail the first backup.
  Object? failWith;

  @override
  BackupQueueState build() => const BackupQueueState();

  @override
  Future<String> enqueue(
    BackupRequest request, {
    required RepositoryConfig repository,
  }) async {
    requests.add(request);
    return 'job';
  }

  // Scheduled runs wait for the backup to finish.
  @override
  Future<BackupQueueJob> runAndWait(
    BackupRequest request, {
    required RepositoryConfig repository,
    Future<void>? cancelWhen,
  }) async {
    requests.add(request);
    if (failWith case final failure?) throw failure;
    return BackupQueueJob(
      id: 'job',
      repository: repository,
      request: request,
      status: BackupQueueJobStatus.succeeded,
      createdAt: DateTime.now(),
    );
  }
}

class _FlakyPolicies implements SyncPolicyService {
  _FlakyPolicies(this._policies);

  final SyncPolicyService _policies;
  bool fail = true;

  @override
  Future<SyncPolicy> getPolicy(String repositoryId) async =>
      fail ? throw StateError('locked') : _policies.getPolicy(repositoryId);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late AppDatabase database;
  late _RecordingBackupQueue backups;
  late ProviderContainer container;
  late FakeSchedulerFfi schedulerFfi;

  setUp(() async {
    database = AppDatabase.test(NativeDatabase.memory());
    backups = _RecordingBackupQueue();
    schedulerFfi = FakeSchedulerFfi()
      ..on('SyncterSchedulerWake', (_) => schedulerOk({'woken': true}));
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        repositoryConfigServiceProvider.overrideWithValue(_Repositories()),
        backupQueueControllerProvider.overrideWith(() => backups),
        schedulerTransportProvider.overrideWithValue(
          SchedulerTransport(schedulerFfi),
        ),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await database.close();
  });

  Future<void> pump(WidgetTester tester, Widget screen) async {
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: screen),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('first run walks what, then how often, then starts a backup', (
    tester,
  ) async {
    await tester.runAsync(
      () => container
          .read(syncPolicyServiceProvider)
          .savePolicy(
            _repository.id,
            const SyncPolicy(syncSources: ['/Users/me/Documents']),
          ),
    );
    var done = false;
    await pump(
      tester,
      BackupPlanScreen(
        repository: _repository,
        firstRun: true,
        onDone: () => done = true,
      ),
    );

    expect(find.text('What should we back up?'), findsOneWidget);
    expect(find.textContaining('Step 2 of 3'), findsOneWidget);
    expect(find.text('Documents'), findsWidgets);
    await tester.tap(find.text('CONTINUE'));
    await tester.pumpAndSettle();

    expect(find.text('How often?'), findsOneWidget);
    await tester.tap(find.text('Every week'));
    await tester.pump();
    await tester.tap(find.text('START FIRST BACKUP'));
    // Saving and queueing touch the database; let real async work finish.
    for (var i = 0; i < 40 && !done; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }

    expect(done, isTrue);
    expect(backups.requests.single.sources, ['/Users/me/Documents']);
    final saved = await tester.runAsync(
      () => container.read(syncPolicyServiceProvider).getPolicy(_repository.id),
    );
    expect(saved!.cronExpression, '@weekly');
    expect(saved.trigger, SyncTrigger.scheduled);
    expect(schedulerFfi.callsFor('SyncterSchedulerWake'), hasLength(1));
  });

  testWidgets('edits an existing plan on one page', (tester) async {
    await tester.runAsync(
      () => container
          .read(syncPolicyServiceProvider)
          .savePolicy(
            _repository.id,
            const SyncPolicy(syncSources: ['/Users/me/Documents']),
          ),
    );
    await pump(tester, const BackupPlanScreen(repository: _repository));

    expect(find.text('Backup plan'), findsOneWidget);
    expect(find.text('Home backup'), findsOneWidget);
    expect(find.text('Documents'), findsWidgets);
    expect(find.text('Every day'), findsOneWidget);
    expect(find.text('SAVE'), findsOneWidget);
    expect(find.text('Skip for now'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a file change plan of a computer says so on a phone', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await tester.runAsync(
      () => container
          .read(syncPolicyServiceProvider)
          .savePolicy(
            _repository.id,
            const SyncPolicy(
              trigger: SyncTrigger.onFileChange,
              syncSources: ['/Users/me/Documents'],
            ),
          ),
    );
    await pump(tester, const BackupPlanScreen(repository: _repository));

    expect(find.text('When files change'), findsOneWidget);
    expect(find.text('Does not run on this phone'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a plan that could not be loaded cannot be saved', (
    tester,
  ) async {
    final policies = _FlakyPolicies(container.read(syncPolicyServiceProvider));
    await tester.runAsync(
      () => container
          .read(syncPolicyServiceProvider)
          .savePolicy(
            _repository.id,
            const SyncPolicy(syncSources: ['/Users/me/Documents']),
          ),
    );
    final local = ProviderContainer(
      parent: container,
      overrides: [syncPolicyServiceProvider.overrideWithValue(policies)],
    );
    addTearDown(local.dispose);
    await pump(
      tester,
      UncontrolledProviderScope(
        container: local,
        child: const BackupPlanScreen(repository: _repository),
      ),
    );
    expect(find.text("Your backup plan couldn't be loaded."), findsOneWidget);
    expect(find.text('SAVE'), findsNothing);

    policies.fail = false;
    await tester.tap(find.text('TRY AGAIN'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Documents'), findsWidgets);
    expect(find.text('SAVE'), findsOneWidget);
  });

  testWidgets('a plan without folders cannot continue', (tester) async {
    await pump(
      tester,
      const BackupPlanScreen(repository: _repository, firstRun: true),
    );

    expect(find.text('No folders yet.'), findsOneWidget);
    expect(
      tester.getSize(find.byType(GateSecondaryButton)).height,
      46,
      reason: 'draws "Add a folder" 46 px high.',
    );
    await tester.tap(find.text('CONTINUE'));
    await tester.pumpAndSettle();
    expect(find.text('What should we back up?'), findsOneWidget);
  });

  testWidgets('first run can skip the plan without saving or starting', (
    tester,
  ) async {
    var done = false;
    await pump(
      tester,
      BackupPlanScreen(
        repository: _repository,
        firstRun: true,
        onDone: () => done = true,
      ),
    );

    expect(find.text('Skip for now'), findsOneWidget);
    await tester.ensureVisible(find.text('Skip for now'));
    await tester.pump();
    await tester.tap(find.text('Skip for now'));
    await tester.pump();

    expect(done, isTrue);
    expect(backups.requests, isEmpty);
    final saved = await tester.runAsync(
      () => container.read(syncPolicyServiceProvider).getPolicy(_repository.id),
    );
    expect(hasBackupPlan(saved!), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('first run can skip from the how-often step', (tester) async {
    await tester.runAsync(
      () => container
          .read(syncPolicyServiceProvider)
          .savePolicy(
            _repository.id,
            const SyncPolicy(syncSources: ['/Users/me/Documents']),
          ),
    );
    var done = false;
    await pump(
      tester,
      BackupPlanScreen(
        repository: _repository,
        firstRun: true,
        onDone: () => done = true,
      ),
    );

    await tester.tap(find.text('CONTINUE'));
    await tester.pumpAndSettle();
    expect(find.text('How often?'), findsOneWidget);
    await tester.ensureVisible(find.text('Skip for now'));
    await tester.pump();
    await tester.tap(find.text('Skip for now'));
    await tester.pump();

    expect(done, isTrue);
    expect(backups.requests, isEmpty);
    expect(tester.takeException(), isNull);
  });

  Future<void> startFirstRunThatFails(
    WidgetTester tester,
    Object failure,
  ) async {
    backups.failWith = failure;
    await tester.runAsync(
      () => container
          .read(syncPolicyServiceProvider)
          .savePolicy(
            _repository.id,
            const SyncPolicy(syncSources: ['/Users/me/Documents']),
          ),
    );
    var done = false;
    await pump(
      tester,
      BackupPlanScreen(
        repository: _repository,
        firstRun: true,
        onDone: () => done = true,
      ),
    );
    await tester.tap(find.text('CONTINUE'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Every week'));
    await tester.pump();
    await tester.tap(find.text('START FIRST BACKUP'));
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(done, isFalse, reason: 'a failed start stays on the screen');
  }

  testWidgets('an empty folder says so and keeps the saved choices', (
    tester,
  ) async {
    await startFirstRunThatFails(
      tester,
      const FfiException(
        'selected folders have no files: /Users/me/Documents',
        code: 'SOURCE_EMPTY',
        exitCode: 1,
      ),
    );

    expect(
      find.text(
        'This folder has no files. Choose a folder that contains files.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining("didn't start"), findsNothing);
    final saved = await tester.runAsync(
      () => container.read(syncPolicyServiceProvider).getPolicy(_repository.id),
    );
    expect(saved!.syncSources, ['/Users/me/Documents']);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'filters that exclude every file do not say the folder is empty',
    (tester) async {
      await startFirstRunThatFails(
        tester,
        const FfiException(
          'filters exclude every file in the selected folders',
          code: 'SOURCE_EMPTY',
          exitCode: 1,
        ),
      );

      expect(
        find.text(
          'Your filters exclude every file. Change the filters to back up.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('This folder has no files'), findsNothing);
    },
  );

  testWidgets('other start failures keep the generic line', (tester) async {
    await startFirstRunThatFails(
      tester,
      const FfiException('engine stopped', code: 'BACKUP_FAILED', exitCode: 2),
    );

    expect(
      find.text(
        "Your choices are saved, but the backup didn't start. "
        'Try "Back up now" on the Backup tab.',
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
