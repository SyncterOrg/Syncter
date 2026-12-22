import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/widgets/tone/tone_sheet.dart';
import 'package:syncter/src/features/account/application/workspace_providers.dart';
import 'package:syncter/src/features/backup/application/backup_plan_provider.dart';
import 'package:syncter/src/features/backup/application/backup_queue_controller.dart';
import 'package:syncter/src/features/dashboard/application/device_condition_changes.dart';
import 'package:syncter/src/features/dashboard/application/recent_files_controller.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/application/storage_check.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/dashboard/domain/snapshot_summary.dart';
import 'package:syncter/src/features/dashboard/presentation/activity_screen.dart'
    show ActivityFeedItem, activityFeedProvider;
import 'package:syncter/src/features/dashboard/presentation/dashboard_screen.dart';
import 'package:syncter/src/features/sync/data/device_conditions.dart';
import 'package:syncter/src/features/sync/domain/sync_types.dart';

import '../../../support/text_fit.dart';

const _repository = RepositoryConfig(
  id: 'photos',
  name: 'Home NAS',
  path: 'photos',
  type: 'rclone',
  remoteName: 'nas',
  rcloneConfig: '{"type":"sftp","loginToken":"t"}',
);

class _Queue extends BackupQueueController {
  _Queue(this.initial);

  final BackupQueueState initial;

  @override
  BackupQueueState build() => initial;
}

class _Conditions implements DeviceConditions {
  String? reason;

  @override
  Future<String?> blockedReason({
    required bool batteryAware,
    required bool chargingOnly,
    required NetworkConstraint network,
  }) async => reason;
}

const _plan = SyncPolicy(
  trigger: SyncTrigger.scheduled,
  cronExpression: '@daily',
  syncSources: ['/Users/alex/Work'],
);

void main() {
  setUpAll(loadToneTestFonts);

  late AppDatabase database;
  late _Conditions conditions;
  late StreamController<int> changes;
  var versionLoads = 0;

  setUp(() {
    database = AppDatabase.test(NativeDatabase.memory());
    conditions = _Conditions();
    changes = StreamController<int>.broadcast();
    versionLoads = 0;
  });

  tearDown(() async {
    await changes.close();
    await database.close();
  });

  Future<void> job(String status, DateTime finishedAt) => database
      .into(database.syncJobs)
      .insert(
        SyncJobsCompanion.insert(
          id: '$status-$finishedAt',
          repositoryId: _repository.id,
          status: Value(status),
          finishedAt: Value(finishedAt.millisecondsSinceEpoch),
          createdAt: finishedAt.millisecondsSinceEpoch,
        ),
      );

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    Object? storageError,
    SyncPolicy policy = _plan,
    BackupQueueState queue = const BackupQueueState(),
    int versions = 12,
    Size size = const Size(390, 1200),
    double textScale = 1,
    List<dynamic> overrides = const [],
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        repositoriesProvider.overrideWith((ref) async => const [_repository]),
        storedSelectedRepositoryIdProvider.overrideWith(
          (ref) async => _repository.id,
        ),
        repositorySnapshotsProvider(_repository).overrideWith((ref) async {
          versionLoads++;
          return const <SnapshotSummary>[];
        }),
        repositoryStatsProvider(_repository).overrideWith((ref) async {
          await ref.watch(repositorySnapshotsProvider(_repository).future);
          return DashboardStats(
            totalSnapshots: versions,
            daysSinceLastBackup: 0,
            lastBackupTime: versions == 0 ? null : DateTime.now(),
            statsLoaded: true,
          );
        }),
        recentFilesProvider(_repository).overrideWith((ref) async => const []),
        activityFeedProvider(_repository)
            .overrideWith((ref) async => const <ActivityFeedItem>[]),
        backupQueueControllerProvider.overrideWith(() => _Queue(queue)),
        backupPolicyProvider(_repository.id)
            .overrideWith((ref) async => policy),
        deviceConditionsProvider.overrideWithValue(conditions),
        deviceConditionChangesProvider.overrideWith((ref) => changes.stream),
        for (final override in overrides) override,
      ],
    );
    addTearDown(container.dispose);
    container.read(selectedRepositoryIdProvider.notifier).set(_repository.id);
    if (storageError != null) {
      container
          .read(storageCheckProvider(_repository.id).notifier)
          .failed(storageError);
    }
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: const DashboardScreen(embedded: true),
        ),
      ),
    );
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    return container;
  }

  testWidgets('a storage that is away is not shown as protected', (
    tester,
  ) async {
    await pump(tester, storageError: const FfiException('no route to host'));

    expect(find.text('PROTECTED'), findsNothing);
    expect(find.text("Home NAS can't\nbe reached"), findsOneWidget);
    expect(find.text('SFTP · Offline'), findsOneWidget);
    expect(find.text('1 backup needs attention'), findsOneWidget);
  });

  testWidgets(
    'a backup without its key does not say that the storage is away',
    (tester) async {
      await pump(
        tester,
        storageError: const FfiException('x', code: 'KEY_NOT_FOUND'),
      );

      expect(find.text('NO KEY'), findsOneWidget);
      expect(find.text('No key on\nthis device'), findsOneWidget);
      expect(
        find.text('Sign in, or connect\nthis backup again.'),
        findsOneWidget,
      );
      expect(find.text('SFTP · No key on this device'), findsOneWidget);
      expect(find.textContaining('be reached'), findsNothing);
    },
  );

  testWidgets('Retry and a network that comes back look at the storage again', (
    tester,
  ) async {
    await pump(tester, storageError: const FfiException('no route to host'));
    expect(versionLoads, 1);

    await tester.tap(find.text('RETRY'));
    await tester.pump();
    await tester.pump();
    expect(versionLoads, 2);

    changes.add(1);
    await tester.pump();
    await tester.pump();
    expect(versionLoads, 3);
  });

  testWidgets('an expired sign-in shows the banner above an unchecked card', (
    tester,
  ) async {
    await pump(
      tester,
      storageError: const FfiException('x', code: 'REMOTE_AUTH_EXPIRED'),
    );

    expect(find.text('Reconnect Cloud Account'), findsOneWidget);
    expect(find.text('NOT CHECKED'), findsOneWidget);
    expect(find.text('PROTECTED'), findsNothing);
    expect(find.text("Home NAS can't\nbe reached"), findsNothing);
    expect(find.text('SFTP · Sign in again'), findsOneWidget);
  });

  testWidgets('an expired sign-in without known versions does not say '
      'protected', (tester) async {
    await pump(
      tester,
      versions: 0,
      storageError: const FfiException('x', code: 'REMOTE_AUTH_EXPIRED'),
    );

    expect(find.text('PROTECTED'), findsNothing);
    expect(find.text('NOT CHECKED'), findsOneWidget);
  });

  testWidgets('a server with a new identity offers Reconnect and says why', (
    tester,
  ) async {
    await pump(
      tester,
      storageError: const FfiException('x', code: 'HOST_KEY_CHANGED'),
    );

    expect(find.text('This server shows a new identity'), findsOneWidget);
    await tester.tap(find.text('RECONNECT'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(toneSheetKey), findsOneWidget);
    expect(find.textContaining('another computer answers'), findsOneWidget);
  });

  testWidgets('a run that failed before the app was opened is still shown', (
    tester,
  ) async {
    final now = DateTime.now();
    await job('done', now.subtract(const Duration(days: 1)));
    await job('dead', now.subtract(const Duration(hours: 1)));
    await pump(tester);

    expect(find.text('BACKUP FAILED'), findsOneWidget);
    expect(find.text('SFTP · Backup failed'), findsOneWidget);
    expect(find.text('1 backup needs attention'), findsOneWidget);

    // A good run written by the background service clears it.
    await job('done', now);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('BACKUP FAILED'), findsNothing);
    expect(find.text('PROTECTED'), findsOneWidget);
  });

  testWidgets('a plan without a good backup for weeks is overdue', (
    tester,
  ) async {
    await job('done', DateTime.now().subtract(const Duration(days: 22)));
    await pump(tester);

    expect(find.text('PROTECTED'), findsNothing);
    expect(find.text('OVERDUE'), findsOneWidget);
    expect(find.text('No backup for\n3 weeks'), findsOneWidget);
    expect(find.text('This backup should run\nevery day.'), findsOneWidget);
    expect(find.text('BACK UP NOW'), findsOneWidget);
  });

  testWidgets('Back up now does not start a second run', (tester) async {
    await pump(
      tester,
      queue: BackupQueueState(
        jobs: [
          BackupQueueJob(
            id: 'job',
            repository: _repository,
            request: const BackupRequest(sources: ['/w'], backupId: 'photos'),
            status: BackupQueueJobStatus.archiving,
            createdAt: DateTime.now(),
          ),
        ],
      ),
    );

    await tester.tap(find.text('BACK UP NOW'));
    await tester.pump();
    expect(find.text('This backup is already running.'), findsOneWidget);
    expect(await database.select(database.syncJobs).get(), isEmpty);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('the paused card goes when the charger is back', (tester) async {
    conditions.reason = 'battery below 20%';
    await pump(tester);
    expect(find.text('Backups paused\non battery'), findsOneWidget);

    conditions.reason = null;
    changes.add(1);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('Backups paused\non battery'), findsNothing);
    expect(find.text('PROTECTED'), findsOneWidget);
  });

  testWidgets('a role that may not add a backup is not offered one', (
    tester,
  ) async {
    await pump(
      tester,
      overrides: [
        activeSpaceProvider.overrideWithValue('team'),
        canStartBackupInSpaceProvider.overrideWith((ref) async => false),
      ],
    );
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    expect(find.text('Refresh'), findsOneWidget);
    expect(find.text('Add location'), findsNothing);
  });

  for (final size in const [Size(320, 1400), Size(1440, 900)]) {
    testWidgets('the new states fit ${size.width.toInt()} px at 1.3 text', (
      tester,
    ) async {
      await pump(
        tester,
        size: size,
        textScale: 1.3,
        storageError: const FfiException('x', code: 'HOST_KEY_CHANGED'),
      );
      expect(tester.takeException(), isNull);

      await pump(
        tester,
        size: size,
        textScale: 1.3,
        versions: 0,
        storageError: const FfiException('x', code: 'REMOTE_AUTH_EXPIRED'),
      );
      expect(tester.takeException(), isNull);

      await pump(
        tester,
        size: size,
        textScale: 1.3,
        storageError: const FfiException('x', code: 'KEY_NOT_FOUND'),
      );
      expect(tester.takeException(), isNull);

      await job('done', DateTime.now().subtract(const Duration(days: 22)));
      await pump(tester, size: size, textScale: 1.3);
      expect(find.text('OVERDUE'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
