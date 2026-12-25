import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:riverpod/misc.dart' show Override;
import 'package:syncter/src/core/database/app_database.dart' hide SyncJob;
import 'package:syncter/src/core/notifications/local_notification_service.dart';
import 'package:syncter/src/core/notifications/root_navigator_key.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_tokens.dart';
import 'package:syncter/src/features/connections/data/connection_service.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/dashboard/presentation/activity_screen.dart'
    as activity;
import 'package:syncter/src/features/folder_sync/application/folder_sync_runner.dart';
import 'package:syncter/src/features/folder_sync/application/folder_sync_run_history.dart';
import 'package:syncter/src/features/folder_sync/application/folder_sync_scheduler.dart';
import 'package:syncter/src/features/folder_sync/application/folder_sync_stop_watcher.dart';
import 'package:syncter/src/features/folder_sync/data/folder_sync_metadata_sync_service.dart';
import 'package:syncter/src/features/folder_sync/data/sync_pair_service.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_empty_side.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_endpoint.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_enums.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_pair.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_run.dart';
import 'package:syncter/src/features/folder_sync/presentation/folder_sync_pair_detail_screen.dart';
import 'package:syncter/src/features/folder_sync/presentation/folder_sync_screen.dart';
import 'package:syncter/src/features/sync/domain/sync_types.dart' show SyncJob;
import 'package:syncter/src/features/sync/presentation/sync_activity_section.dart';

class _UnusedConnections implements ConnectionService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoopMetadata implements FolderSyncMetadataSyncService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<FolderSyncMetadataSyncResult> sync() async =>
      const FolderSyncMetadataSyncResult(cloudUnavailable: true);
}

class _UnusedRunner extends FolderSyncRunner {
  _UnusedRunner({required super.pairs})
    : super(connections: _UnusedConnections());

  @override
  Future<SyncRun> start(
    String pairId, {
    bool dryRun = false,
    String trigger = 'manual',
    bool resync = false,
    String resyncMode = 'newer',
    String? confirmReviewId,
  }) async => SyncRun(
    id: 'run-new',
    pairId: pairId,
    triggerType: trigger,
    mode: SyncMode.copy,
    dryRun: dryRun,
    status: SyncRunStatus.running,
    startedAt: DateTime.now(),
  );

  @override
  Future<void> cancel(String pairId) async {}

  // No app storage on the test host: the card reads the review from the
  // run's own `stats_json`.
  @override
  Future<SyncEmptySideReview?> loadReview(String pairId) async => null;
}

class _FakeNotifications extends LocalNotificationService {
  bool allowed = true;
  final List<
    ({int id, String title, String body, bool success, String? payload})
  >
  shown = [];

  @override
  Future<bool> canPostNotifications() async => allowed;

  @override
  Future<void> showResult({
    required int notificationId,
    required String title,
    required String body,
    required bool success,
    String? payload,
  }) async {
    shown.add((
      id: notificationId,
      title: title,
      body: body,
      success: success,
      payload: payload,
    ));
  }
}

const _repository = RepositoryConfig(
  id: 'repo-1',
  name: 'Work files',
  path: '/backup/workfiles',
);

Map<String, Object?> _review({
  String kind = 'delete',
  String side = 'source',
  String name = 'Edits',
  int count = 312,
  String? reason,
}) => {
  'id': '7f3c9a11b2d4e5f6',
  'kind': kind,
  'side': side,
  'path': side == 'source' ? '/Users/me/Pictures/Edits' : 'workfiles/Backup',
  'name': name,
  'reason': ?reason,
  'files': [
    {'path': 'Edits/IMG_0412.jpg', 'size': 14889779},
  ],
  'count': count,
  'bytes': 4096000,
};

Map<String, Object?> _waiting() => {
  'side': 'destination',
  'path': 'workfiles/Backup',
  'name': 'Backup',
  'try': 2,
  'tries': 3,
  'next_check_at': '2026-12-17T10:00:00Z',
};

SyncPair _pair({
  String id = 'pair-1',
  String name = 'Photo edits',
  SyncMode mode = SyncMode.twoWay,
  SyncPairStatus status = SyncPairStatus.idle,
  String destinationPath = 'workfiles/photo-edits',
}) {
  return SyncPair(
    id: id,
    repositoryId: _repository.id,
    name: name,
    sources: const [
      SyncEndpoint(
        kind: 'local',
        path: '/Users/me/Pictures/Edits',
        localPath: '~/Pictures/Edits',
      ),
    ],
    destinations: [
      SyncEndpoint(
        kind: 'remote',
        connectionId: 'connection-1',
        remoteName: 'r2',
        path: destinationPath,
      ),
    ],
    mode: mode,
    status: status,
    createdAt: DateTime(2026, 1, 1),
    updatedAt: DateTime(2026, 1, 1),
  );
}

SyncRun _run({
  required String pairId,
  required SyncRunStatus status,
  String id = 'run-1',
  String trigger = 'scheduled',
  SyncMode mode = SyncMode.twoWay,
  Map<String, Object?>? stats,
  String? errorMessage,
  DateTime? startedAt,
  DateTime? finishedAt,
}) => SyncRun(
  id: id,
  pairId: pairId,
  triggerType: trigger,
  mode: mode,
  status: status,
  startedAt: startedAt ?? DateTime(2026, 12, 16, 9, 40),
  finishedAt: status == SyncRunStatus.running
      ? null
      : finishedAt ?? DateTime(2026, 12, 16, 9, 41),
  statsJson: jsonEncode(stats ?? const <String, Object?>{}),
  errorMessage: errorMessage,
);

const _emptySideError =
    'SOURCE_EMPTY: source folder is empty; nothing was changed';

ThemeData _theme() => AppThemeBuilder.build(
  preset: AppThemeCatalog.presets.first,
  brightness: Brightness.dark,
);

Future<void> _waitFor(
  WidgetTester tester,
  bool Function() condition, {
  int tries = 300,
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
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase database;
  late SyncPairService pairs;

  setUp(() {
    database = AppDatabase.test(NativeDatabase.memory());
    pairs = SyncPairService(database);
  });

  tearDown(() async {
    await database.close();
  });

  List<Override> overrides() => [
    appDatabaseProvider.overrideWithValue(database),
    syncPairServiceProvider.overrideWithValue(pairs),
    folderSyncRunnerProvider.overrideWithValue(_UnusedRunner(pairs: pairs)),
    folderSyncSchedulerProvider.overrideWithValue(
      FolderSyncScheduler(
        pairs: pairs,
        runner: _UnusedRunner(pairs: pairs),
      ),
    ),
    folderSyncMetadataSyncServiceProvider.overrideWithValue(_NoopMetadata()),
    // The row's pair-page action resolves the repository through this.
    repositoriesProvider.overrideWith((ref) async => const [_repository]),
  ];

  void setSize(WidgetTester tester, Size size) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
  }

  Future<void> pumpHost(WidgetTester tester, Widget child) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides(),
        child: MaterialApp(
          theme: _theme(),
          navigatorKey: rootNavigatorKey,
          home: Scaffold(body: child),
        ),
      ),
    );
  }

  group('pair rows', () {
    testWidgets('the empty-side row reads the amber stop line', (tester) async {
      setSize(tester, const Size(390, 844));
      await tester.runAsync(() async {
        await pairs.save(_pair(id: 'pair-empty', status: SyncPairStatus.error));
        await pairs.save(
          _pair(
            id: 'pair-docs',
            name: 'Documents mirror',
            mode: SyncMode.copy,
            destinationPath: 'workfiles/documents',
          ),
        );
        await pairs.saveRun(
          _run(
            pairId: 'pair-empty',
            status: SyncRunStatus.failed,
            stats: {'review': _review()},
            errorMessage: _emptySideError,
          ),
        );
      });
      await pumpHost(tester, const FolderSyncScreen(repository: _repository));
      await _waitFor(
        tester,
        () =>
            find.text('Sync stopped · “Edits” is empty').evaluate().isNotEmpty,
      );

      expect(find.text('Copy · Up to date'), findsOneWidget);
      // The rose access line never takes the amber one's place.
      expect(find.textContaining("Can't read"), findsNothing);
      expect(tester.takeException(), isNull);

      // The stopped row opens the pair page (brief item 5).
      await tester.tap(find.text('Sync stopped · “Edits” is empty'));
      await tester.pumpAndSettle();
      expect(find.text('Two-way · Sync stopped'), findsOneWidget);
      expect(find.text('“Edits” is empty'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
    });

    testWidgets('the waiting row reads the waiting line', (tester) async {
      setSize(tester, const Size(390, 844));
      await tester.runAsync(() async {
        await pairs.save(
          _pair(
            id: 'pair-waiting',
            mode: SyncMode.mirror,
            status: SyncPairStatus.syncing,
            destinationPath: 'workfiles/Backup',
          ),
        );
        await pairs.save(
          _pair(
            id: 'pair-docs',
            name: 'Documents mirror',
            mode: SyncMode.copy,
            destinationPath: 'workfiles/documents',
          ),
        );
        await pairs.saveRun(
          _run(
            pairId: 'pair-waiting',
            status: SyncRunStatus.running,
            stats: {'waiting': _waiting()},
          ),
        );
      });
      await pumpHost(tester, const FolderSyncScreen(repository: _repository));
      await _waitFor(
        tester,
        () => find
            .text('Waiting for “Backup” · try 2 of 3')
            .evaluate()
            .isNotEmpty,
      );

      expect(find.text('Mirror · Syncing'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
    });
  });

  group('sync activity rows', () {
    testWidgets('the empty-side stop and the wait read their amber lines', (
      tester,
    ) async {
      late SyncJob emptySide;
      late SyncJob waiting;
      await tester.runAsync(() async {
        await pairs.save(_pair(id: 'pair-empty'));
        await pairs.save(
          _pair(
            id: 'pair-waiting',
            mode: SyncMode.mirror,
            destinationPath: 'workfiles/Backup',
          ),
        );
        // The pair page these rows open reads the run back from the ledger.
        await pairs.saveRun(
          _run(
            pairId: 'pair-empty',
            status: SyncRunStatus.failed,
            stats: {'review': _review()},
            errorMessage: _emptySideError,
          ),
        );
        await pairs.saveRun(
          _run(
            pairId: 'pair-waiting',
            id: 'run-2',
            status: SyncRunStatus.running,
            mode: SyncMode.mirror,
            stats: {'waiting': _waiting()},
          ),
        );
        final emptyRow = await (database.select(
          database.syncPairs,
        )..where((table) => table.id.equals('pair-empty'))).getSingle();
        final waitingRow = await (database.select(
          database.syncPairs,
        )..where((table) => table.id.equals('pair-waiting'))).getSingle();
        emptySide = folderSyncRunJob(
          run: _run(
            pairId: 'pair-empty',
            status: SyncRunStatus.failed,
            stats: {'review': _review()},
            errorMessage: _emptySideError,
          ),
          pair: emptyRow,
        );
        waiting = folderSyncRunJob(
          run: _run(
            pairId: 'pair-waiting',
            status: SyncRunStatus.running,
            mode: SyncMode.mirror,
            stats: {'waiting': _waiting()},
          ),
          pair: waitingRow,
        );
      });

      expect(emptySide.emptySideDetail, 'Sync stopped · “Edits” is empty');
      expect(emptySide.stopDetail, isNull);
      expect(waiting.waitingDetail, 'Waiting for “Backup” · try 2 of 3');

      setSize(tester, const Size(390, 844));
      await pumpHost(tester, SyncJobRow(job: emptySide));
      expect(find.text('Sync stopped · “Edits” is empty'), findsOneWidget);
      expect(find.text('Two-way · Scheduled'), findsOneWidget);
      expect(find.byType(SyncJobRow), findsOneWidget);
      // The stopped row opens the pair page (brief item 5).
      await tester.tap(find.text('Sync stopped · “Edits” is empty'));
      await _waitFor(
        tester,
        () => find.text('Two-way · Sync stopped').evaluate().isNotEmpty,
      );
      expect(find.text('“Edits” is empty'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());

      await pumpHost(tester, SyncJobRow(job: waiting));
      expect(find.text('Waiting for “Backup” · try 2 of 3'), findsOneWidget);
      expect(find.text('Mirror · Scheduled'), findsOneWidget);
      // The waiting row is not the running row: no percentage, no bar.
      expect(find.text('0%'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
    });
  });

  group('Activity page row', () {
    test('the empty-side stop names the pair and its empty side', () {
      final item = activity.folderRunActivityItem(
        id: 'run-empty',
        pairId: 'pair-1',
        status: 'failed',
        startedAt: 1797442800000,
        finishedAt: 1797442860000,
        errorMessage: _emptySideError,
        pairName: 'Photo edits',
        sourceFolder: 'Edits',
        destinationFolder: 'photo-edits',
        stopReview: SyncEmptySideReview.tryParse(_review()),
        stats: activity.folderRunStats(jsonEncode({'review': _review()})),
      );
      expect(item.title, 'Sync stopped');
      expect(item.subtitle, 'Photo edits · “Edits” is empty');
      expect(item.role, ToneRole.amber);
      expect(item.icon, 'refresh-cw');
      expect(item.openPairPage, isTrue);
      expect(item.pairId, 'pair-1');
    });

    test('a stop for another reason says that reason', () {
      final item = activity.folderRunActivityItem(
        id: 'run-changed',
        pairId: 'pair-1',
        status: 'failed',
        startedAt: 1797442800000,
        finishedAt: 1797442860000,
        errorMessage: _emptySideError,
        pairName: 'Photo edits',
        stopReview: SyncEmptySideReview.tryParse(
          _review(kind: 'copy', reason: 'all_changed'),
        ),
        stats: activity.folderRunStats('{}'),
      );
      expect(item.subtitle, 'Photo edits · Every file in “Edits” was changed');
    });

    testWidgets('tapping the empty-side row opens the pair page', (
      tester,
    ) async {
      setSize(tester, const Size(390, 844));
      await tester.runAsync(() async {
        await pairs.save(_pair(id: 'pair-empty', status: SyncPairStatus.error));
        await pairs.saveRun(
          _run(
            pairId: 'pair-empty',
            status: SyncRunStatus.failed,
            stats: {'review': _review()},
            errorMessage: _emptySideError,
          ),
        );
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...overrides(),
            activity
                .activityFeedProvider(_repository)
                .overrideWith(
                  (ref) async => [
                    activity.folderRunActivityItem(
                      id: 'run-1',
                      pairId: 'pair-empty',
                      status: 'failed',
                      startedAt: 1797442800000,
                      finishedAt: 1797442860000,
                      errorMessage: _emptySideError,
                      pairName: 'Photo edits',
                      stopReview: SyncEmptySideReview.tryParse(_review()),
                      stats: activity.folderRunStats(
                        jsonEncode({'review': _review()}),
                      ),
                    ),
                  ],
                ),
          ],
          child: MaterialApp(
            theme: _theme(),
            navigatorKey: rootNavigatorKey,
            home: const Scaffold(
              body: activity.ActivityScreen(repository: _repository),
            ),
          ),
        ),
      );
      await _waitFor(
        tester,
        () => find.text('Photo edits · “Edits” is empty').evaluate().isNotEmpty,
      );

      await tester.tap(find.text('Photo edits · “Edits” is empty'));
      await _waitFor(
        tester,
        () => find.text('Two-way · Sync stopped').evaluate().isNotEmpty,
      );
      expect(find.text('“Edits” is empty'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
    });
  });

  group('stop watcher notification', () {
    late _FakeNotifications notifications;
    VoidCallback stopWatcher = () {};

    Future<void> startWatcher() async {
      notifications = _FakeNotifications();
      stopWatcher = startFolderSyncStopWatcher(
        database: database,
        pairs: pairs,
        notifications: notifications,
      );
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }

    tearDown(() {
      stopWatcher();
    });

    test(
      'the delete case posts the empty-side copy with the pair payload',
      () async {
        await pairs.save(_pair(id: 'pair-1'));
        await startWatcher();
        await pairs.saveRun(
          _run(
            pairId: 'pair-1',
            status: SyncRunStatus.failed,
            finishedAt: DateTime.now(),
            stats: {'review': _review()},
            errorMessage: _emptySideError,
          ),
        );
        await _waitForNotifications(() => notifications.shown.isNotEmpty);

        final note = notifications.shown.single;
        expect(note.title, 'Sync stopped, nothing was deleted');
        expect(
          note.body,
          '“Edits” is empty on this device. Check the folder, or review what '
          'a sync would delete.',
        );
        expect(note.payload, 'folder-sync:pair-1');
        expect(notifications.onNotificationTap, isNotNull);
      },
    );

    test('the copy case posts the copy wording', () async {
      await pairs.save(
        _pair(
          id: 'pair-1',
          mode: SyncMode.mirror,
          destinationPath: 'workfiles/Backup',
        ),
      );
      await startWatcher();
      await pairs.saveRun(
        _run(
          pairId: 'pair-1',
          status: SyncRunStatus.failed,
          finishedAt: DateTime.now(),
          stats: {
            'review': _review(
              kind: 'copy',
              side: 'destination',
              name: 'Backup',
            ),
          },
          errorMessage: _emptySideError,
        ),
      );
      await _waitForNotifications(() => notifications.shown.isNotEmpty);

      final note = notifications.shown.single;
      expect(note.title, 'Sync stopped, nothing was copied');
      expect(
        note.body,
        '“Backup” is empty on this device. Check the folder, or review what '
        'a sync would copy.',
      );
      expect(note.payload, 'folder-sync:pair-1');
    });

    test('a manual run never notifies', () async {
      await pairs.save(_pair(id: 'pair-1'));
      await startWatcher();
      await pairs.saveRun(
        _run(
          pairId: 'pair-1',
          trigger: 'manual',
          status: SyncRunStatus.failed,
          stats: {'review': _review()},
          errorMessage: _emptySideError,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(notifications.shown, isEmpty);
    });
  });

  testWidgets('the notification action opens the pair page', (tester) async {
    final notifications = _FakeNotifications();
    // App level owns the route: the watcher hands the pair and
    // its repository over, the test pushes the page like main.dart does.
    openFolderSyncPairPage = (pair, repository) {
      rootNavigatorKey.currentState?.push(
        MaterialPageRoute<void>(
          builder: (_) =>
              FolderSyncPairDetailScreen(pair: pair, repository: repository),
        ),
      );
    };
    addTearDown(() => openFolderSyncPairPage = null);
    await tester.runAsync(() async {
      await database
          .into(database.repositories)
          .insert(
            RepositoriesCompanion.insert(
              id: _repository.id,
              name: _repository.name,
              path: _repository.path,
              password: '',
            ),
          );
      await pairs.save(_pair(id: 'pair-1', status: SyncPairStatus.error));
      await pairs.saveRun(
        _run(
          pairId: 'pair-1',
          status: SyncRunStatus.failed,
          finishedAt: DateTime.now(),
          stats: {'review': _review()},
          errorMessage: _emptySideError,
        ),
      );
    });
    final stopWatcher = startFolderSyncStopWatcher(
      database: database,
      pairs: pairs,
      notifications: notifications,
    );
    addTearDown(stopWatcher);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 400)),
    );
    await pumpHost(tester, const SizedBox.shrink());

    expect(notifications.onNotificationTap, isNotNull);
    notifications.onNotificationTap!('folder-sync:pair-1');
    await _waitFor(
      tester,
      () => find.text('Two-way · Sync stopped').evaluate().isNotEmpty,
    );

    expect(find.text('“Edits” is empty'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 50));
  });
}

/// Waits for the watcher's async evaluate pass outside a widget test.
Future<void> _waitForNotifications(bool Function() condition) async {
  for (var i = 0; i < 200 && !condition(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(condition(), isTrue);
}
