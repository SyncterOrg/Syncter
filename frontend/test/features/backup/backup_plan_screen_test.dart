import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/features/backup/application/backup_queue_controller.dart';
import 'package:syncter/src/features/backup/presentation/backup_plan_screen.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/sync/data/sync_policy_service.dart';
import 'package:syncter/src/features/sync/domain/sync_types.dart';

const _repository = RepositoryConfig(
  id: 'repo-1',
  name: 'Home backup',
  path: '/Volumes/Backup',
  password: 'pw',
);

class _Repositories implements RepositoryConfigService {
  @override
  Future<List<RepositoryConfig>> getRepositories() async => const [_repository];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecordingBackupQueue extends BackupQueueController {
  final requests = <BackupRequest>[];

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
    return BackupQueueJob(
      id: 'job',
      repository: repository,
      request: request,
      status: BackupQueueJobStatus.succeeded,
      createdAt: DateTime.now(),
    );
  }
}

void main() {
  late AppDatabase database;
  late _RecordingBackupQueue backups;
  late ProviderContainer container;

  setUp(() async {
    database = AppDatabase.test(NativeDatabase.memory());
    backups = _RecordingBackupQueue();
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        repositoryConfigServiceProvider.overrideWithValue(_Repositories()),
        backupQueueControllerProvider.overrideWith(() => backups),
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

  testWidgets('a plan without folders cannot continue', (tester) async {
    await pump(
      tester,
      const BackupPlanScreen(repository: _repository, firstRun: true),
    );

    expect(find.text('No folders yet.'), findsOneWidget);
    expect(find.text('Add at least one folder to continue.'), findsOneWidget);
    await tester.tap(find.text('CONTINUE'));
    await tester.pumpAndSettle();
    expect(find.text('What should we back up?'), findsOneWidget);
  });
}
