import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:riverpod/misc.dart' show Override;
import 'package:syncter/src/core/database/app_database.dart' hide SyncJob;
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_sheet.dart';
import 'package:syncter/src/features/connections/data/connection_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/folder_sync/application/folder_sync_runner.dart';
import 'package:syncter/src/features/folder_sync/application/folder_sync_scheduler.dart';
import 'package:syncter/src/features/folder_sync/data/folder_sync_metadata_sync_service.dart';
import 'package:syncter/src/features/folder_sync/data/sync_pair_service.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_empty_side.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_endpoint.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_enums.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_pair.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_run.dart';
import 'package:syncter/src/features/folder_sync/presentation/folder_sync_pair_detail_screen.dart';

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

/// Records every start so a test can read the confirm id the sheet passed.
class _RecordingRunner extends FolderSyncRunner {
  _RecordingRunner({required super.pairs})
    : super(connections: _UnusedConnections());

  final List<({String pairId, bool dryRun, String? confirmReviewId})> starts =
      [];

  /// Set by a test that drives the engine-call path: the card reads the
  /// saved review back when the run's own stats carry none.
  SyncEmptySideReview? loadedReview;

  /// Set by a test that drives the failure path: `SyncLoadReview` failing
  /// must leave the card on the run's own stats.
  Object? loadReviewError;

  @override
  Future<SyncEmptySideReview?> loadReview(String pairId) async {
    final error = loadReviewError;
    if (error != null) throw error;
    return loadedReview;
  }

  @override
  Future<SyncRun> start(
    String pairId, {
    bool dryRun = false,
    String trigger = 'manual',
    bool resync = false,
    String resyncMode = 'newer',
    String? confirmReviewId,
  }) async {
    starts.add((
      pairId: pairId,
      dryRun: dryRun,
      confirmReviewId: confirmReviewId,
    ));
    return SyncRun(
      id: 'run-${starts.length}',
      pairId: pairId,
      triggerType: trigger,
      mode: SyncMode.copy,
      dryRun: dryRun,
      status: SyncRunStatus.running,
      startedAt: DateTime.now(),
    );
  }

  @override
  Future<void> cancel(String pairId) async {}
}

const _repository = RepositoryConfig(
  id: 'repo-1',
  name: 'Work files',
  path: '/backup/workfiles',
);

/// The first five files of the review, then the three adds: eight paths
/// behind a review count of 312, so every number on screen must come from
/// `count`, never from the list length.
const _reviewFiles = [
  {'path': 'Edits/IMG_0412.jpg', 'size': 14889779},
  {'path': 'Edits/IMG_0455.jpg', 'size': 13421773},
  {'path': 'Edits/IMG_0461.jpg', 'size': 16882074},
  {'path': 'Edits/IMG_0470.jpg', 'size': 12163482},
  {'path': 'Edits/IMG_0482.jpg', 'size': 16043213},
  {'path': 'Edits/IMG_0494.jpg', 'size': 14365491},
  {'path': 'Edits/IMG_0501.jpg', 'size': 16672768},
  {'path': 'Edits/IMG_0517.jpg', 'size': 12792627},
];

Map<String, Object?> _review({
  String id = '7f3c9a11b2d4e5f6',
  String kind = 'delete',
  String side = 'source',
  String name = 'Edits',
  int count = 312,
  String? reason,
}) => {
  'id': id,
  'kind': kind,
  'side': side,
  'path': side == 'source' ? '/Users/me/Pictures/Edits' : 'workfiles/Backup',
  'name': name,
  'reason': ?reason,
  'files': _reviewFiles,
  'count': count,
  'bytes': 4096000,
};

SyncPair _pair({
  String id = 'pair-1',
  String name = 'Photo edits',
  SyncMode mode = SyncMode.twoWay,
  SyncPairStatus status = SyncPairStatus.idle,
  String sourcePath = '/Users/me/Pictures/Edits',
  String sourceLocalPath = '~/Pictures/Edits',
  String destinationPath = 'workfiles/photo-edits',
}) {
  return SyncPair(
    id: id,
    repositoryId: _repository.id,
    name: name,
    sources: [
      SyncEndpoint(kind: 'local', path: sourcePath, localPath: sourceLocalPath),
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
  late _RecordingRunner runner;

  setUp(() {
    database = AppDatabase.test(NativeDatabase.memory());
    pairs = SyncPairService(database);
    runner = _RecordingRunner(pairs: pairs);
  });

  tearDown(() async {
    await database.close();
  });

  List<Override> overrides() => [
    appDatabaseProvider.overrideWithValue(database),
    syncPairServiceProvider.overrideWithValue(pairs),
    folderSyncRunnerProvider.overrideWithValue(runner),
    folderSyncSchedulerProvider.overrideWithValue(
      FolderSyncScheduler(pairs: pairs, runner: runner),
    ),
    folderSyncMetadataSyncServiceProvider.overrideWithValue(_NoopMetadata()),
  ];

  void setSize(WidgetTester tester, Size size) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
  }

  Future<void> pumpDetail(
    WidgetTester tester,
    SyncPair pair, {
    Size size = const Size(390, 900),
  }) async {
    setSize(tester, size);
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides(),
        child: MaterialApp(
          theme: _theme(),
          home: FolderSyncPairDetailScreen(pair: pair, repository: _repository),
        ),
      ),
    );
  }

  /// Saves the empty-side stop (or the wait) the pair page reads. Run inside
  /// `tester.runAsync`: the test database answers on a real isolate.
  Future<void> seedStop(
    SyncPair pair, {
    Map<String, Object?>? review,
    SyncRunStatus status = SyncRunStatus.failed,
    Map<String, Object?>? waiting,
    DateTime? startedAt,
  }) async {
    // A run row the runner saved also points the pair at it, so the two-way
    // first-run resync choice never asks on a stopped pair.
    await pairs.save(pair.copyWith(lastRunId: 'run-1'));
    final stats = <String, Object?>{
      if (review != null) 'review': review,
      if (waiting != null) 'waiting': waiting,
    };
    await pairs.saveRun(
      SyncRun(
        id: 'run-1',
        pairId: pair.id,
        triggerType: 'manual',
        mode: pair.mode,
        status: status,
        startedAt: startedAt ?? DateTime(2026, 12, 16, 9, 40),
        finishedAt: status == SyncRunStatus.running
            ? null
            : DateTime(2026, 12, 16, 9, 41),
        statsJson: jsonEncode(stats),
        errorMessage: status == SyncRunStatus.failed
            ? 'SOURCE_EMPTY: source folder is empty; nothing was changed'
            : null,
      ),
    );
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 50));
  }

  testWidgets('empty side stopped shows the amber card and copy', (
    tester,
  ) async {
    final pair = _pair(status: SyncPairStatus.error);
    await tester.runAsync(() async {
      await seedStop(pair, review: _review());
    });
    await pumpDetail(tester, pair);
    await _waitFor(
      tester,
      () => find.text('“Edits” is empty').evaluate().isNotEmpty,
    );

    expect(find.text('Nothing was deleted.'), findsOneWidget);
    expect(find.text('REVIEW'), findsOneWidget);
    expect(find.text('TRY AGAIN'), findsOneWidget);
    expect(find.text('Two-way · Sync stopped'), findsOneWidget);
    expect(find.text('Last run · Sync stopped'), findsOneWidget);
    // The rose access card and its actions never appear for an empty side.
    expect(find.text("Syncter can't read “Edits”"), findsNothing);
    expect(find.text('CHOOSE THE FOLDER AGAIN'), findsNothing);
    // The design draws nothing else on the phone's stopped state.
    expect(find.text('RUN NOW'), findsNothing);
    expect(find.text('RECENT RUNS'), findsNothing);
    expect(find.text('No unresolved conflicts.'), findsNothing);
    expect(tester.takeException(), isNull);
    await settle(tester);
  });

  testWidgets('copy case stopped names the empty destination', (tester) async {
    final pair = _pair(
      mode: SyncMode.mirror,
      status: SyncPairStatus.error,
      destinationPath: 'workfiles/Backup',
    );
    await tester.runAsync(() async {
      await seedStop(
        pair,
        review: _review(kind: 'copy', side: 'destination', name: 'Backup'),
      );
    });
    await pumpDetail(tester, pair);
    await _waitFor(
      tester,
      () => find.text('“Backup” is empty').evaluate().isNotEmpty,
    );

    expect(find.text('Nothing was copied.'), findsOneWidget);
    expect(find.text('Mirror · Sync stopped'), findsOneWidget);
    expect(find.text('REVIEW'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await settle(tester);
  });

  for (final (reason, kind, title, body, sheet, why, confirm) in [
    (
      'many_deleted',
      'delete',
      'Many files were deleted from “Edits”',
      'Nothing was deleted.',
      'Delete 312 files?',
      'Many files were deleted from one side of Photo edits, so this sync '
          'would delete 312 files from the other side. Confirming runs it '
          'once; the protection stays on for later runs.',
      'DELETE THESE FILES',
    ),
    (
      'all_changed',
      'copy',
      'Every file in “Edits” was changed',
      'Nothing was copied.',
      'Copy 312 files?',
      'Every file on one side of Photo edits was changed, so this sync would '
          'copy 312 files to the other side. Confirming runs it once; the '
          'protection stays on for later runs.',
      'COPY THEM',
    ),
  ]) {
    testWidgets('a stop for $reason says so on the card and the sheet', (
      tester,
    ) async {
      final pair = _pair(status: SyncPairStatus.error);
      await tester.runAsync(() async {
        await seedStop(
          pair,
          review: _review(kind: kind, reason: reason),
        );
      });
      await pumpDetail(tester, pair);
      await _waitFor(tester, () => find.text(title).evaluate().isNotEmpty);
      expect(find.text(body), findsOneWidget);
      expect(find.textContaining('is empty'), findsNothing);

      await tester.tap(find.text('REVIEW'));
      await tester.pumpAndSettle();
      expect(find.text(sheet), findsOneWidget);
      expect(find.text(why), findsOneWidget);
      expect(find.text(confirm), findsOneWidget);
      expect(tester.takeException(), isNull);
      await settle(tester);
    });
  }

  testWidgets('waiting reads the waiting line with the detail under it', (
    tester,
  ) async {
    final pair = _pair(mode: SyncMode.mirror, status: SyncPairStatus.syncing);
    await tester.runAsync(() async {
      await seedStop(
        pair,
        review: null,
        status: SyncRunStatus.running,
        waiting: {
          'side': 'destination',
          'path': 'workfiles/Backup',
          'name': 'Backup',
          'try': 2,
          'tries': 3,
          'next_check_at': '2026-12-17T10:00:00Z',
        },
      );
    });
    await pumpDetail(tester, pair);
    await _waitFor(
      tester,
      () => find
          .text('Last run · Waiting for “Backup” · try 2 of 3')
          .evaluate()
          .isNotEmpty,
    );

    expect(find.text('3 tries · 1 minute apart'), findsOneWidget);
    // Cancel stays while the run waits.
    expect(find.text('CANCEL'), findsOneWidget);
    expect(find.text('SYNC STOPPED'), findsNothing);
    expect(find.text('RUN NOW'), findsNothing);
    expect(tester.takeException(), isNull);
    await settle(tester);
  });

  testWidgets('REVIEW sheet lists five files and grows on Show all', (
    tester,
  ) async {
    final pair = _pair(status: SyncPairStatus.error);
    await tester.runAsync(() async {
      await seedStop(pair, review: _review());
    });
    await pumpDetail(tester, pair);
    await _waitFor(tester, () => find.text('REVIEW').evaluate().isNotEmpty);
    await tester.tap(find.text('REVIEW'));
    await tester.pumpAndSettle();

    expect(find.text('Delete 312 files?'), findsOneWidget);
    expect(
      find.text(
        'One side of Photo edits is empty, so this sync would delete 312 '
        'files from the other side. Confirming runs it once; the protection '
        'stays on for later runs.',
      ),
      findsOneWidget,
    );
    // The first five files only, with their sizes.
    expect(find.text('Edits/IMG_0412.jpg'), findsOneWidget);
    expect(find.text('Edits/IMG_0482.jpg'), findsOneWidget);
    expect(find.text('Edits/IMG_0494.jpg'), findsNothing);
    expect(find.text('14.2 MB'), findsOneWidget);
    expect(find.text('Show all 312 files'), findsOneWidget);
    expect(find.text('DELETE THESE FILES'), findsOneWidget);
    expect(find.text('KEEP THEM'), findsOneWidget);
    expect(find.text('COPY THEM AGAIN'), findsNothing);

    await tester.tap(find.text('Show all 312 files'));
    await tester.pumpAndSettle();

    expect(find.text('Show fewer'), findsOneWidget);
    expect(find.text('Edits/IMG_0517.jpg'), findsOneWidget);
    // Eight of them are named here.
    expect(find.text('and 304 more files'), findsOneWidget);
    // The count on the sheet never comes from the list length.
    expect(find.text('Delete 312 files?'), findsOneWidget);
    expect(find.text('Show all 312 files'), findsNothing);
    expect(tester.takeException(), isNull);
    await settle(tester);
  });

  testWidgets('copy sheet offers Copy them again and Keep stopped', (
    tester,
  ) async {
    final pair = _pair(
      mode: SyncMode.mirror,
      status: SyncPairStatus.error,
      destinationPath: 'workfiles/Backup',
    );
    await tester.runAsync(() async {
      await seedStop(
        pair,
        review: _review(kind: 'copy', side: 'destination', name: 'Backup'),
      );
    });
    await pumpDetail(tester, pair);
    await _waitFor(tester, () => find.text('REVIEW').evaluate().isNotEmpty);
    await tester.tap(find.text('REVIEW'));
    await tester.pumpAndSettle();

    expect(find.text('Copy 312 files again?'), findsOneWidget);
    expect(
      find.text(
        'The destination of Photo edits is empty, so this sync would copy '
        '312 files again. Confirming runs it once; the protection stays on '
        'for later runs.',
      ),
      findsOneWidget,
    );
    expect(find.text('COPY THEM AGAIN'), findsOneWidget);
    expect(find.text('KEEP STOPPED'), findsOneWidget);
    expect(find.text('DELETE THESE FILES'), findsNothing);
    expect(find.text('Show all 312 files'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await settle(tester);
  });

  testWidgets('confirming the REVIEW sheet starts the run with its id', (
    tester,
  ) async {
    final pair = _pair(status: SyncPairStatus.error);
    await tester.runAsync(() async {
      await seedStop(pair, review: _review());
    });
    await pumpDetail(tester, pair);
    await _waitFor(tester, () => find.text('REVIEW').evaluate().isNotEmpty);
    await tester.tap(find.text('REVIEW'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('DELETE THESE FILES'));
    await tester.pumpAndSettle();
    await _waitFor(tester, () => runner.starts.isNotEmpty);

    expect(runner.starts.single.pairId, pair.id);
    expect(runner.starts.single.dryRun, isFalse);
    expect(runner.starts.single.confirmReviewId, '7f3c9a11b2d4e5f6');
    await settle(tester);
  });

  testWidgets('a stop again after the confirm shows the new numbers', (
    tester,
  ) async {
    final pair = _pair(status: SyncPairStatus.error);
    await tester.runAsync(() async {
      await seedStop(pair, review: _review());
      // The confirm kept files and stopped again with a new review
      // A newer run row with a new id and count.
      await pairs.saveRun(
        SyncRun(
          id: 'run-2',
          pairId: pair.id,
          mode: pair.mode,
          status: SyncRunStatus.failed,
          startedAt: DateTime(2026, 12, 16, 9, 50),
          finishedAt: DateTime(2026, 12, 16, 9, 51),
          statsJson: jsonEncode({
            'review': _review(id: 'aa11bb22cc33dd44', count: 5),
          }),
          errorMessage:
              'SOURCE_EMPTY: source folder is empty; nothing was changed',
        ),
      );
    });
    await pumpDetail(tester, pair);
    await _waitFor(
      tester,
      () => find.text('“Edits” is empty').evaluate().isNotEmpty,
    );
    await tester.tap(find.text('REVIEW'));
    await tester.pumpAndSettle();

    expect(find.text('Delete 5 files?'), findsOneWidget);
    await tester.tap(find.text('DELETE THESE FILES'));
    await tester.pumpAndSettle();
    await _waitFor(tester, () => runner.starts.isNotEmpty);
    expect(runner.starts.single.confirmReviewId, 'aa11bb22cc33dd44');
    await settle(tester);
  });

  testWidgets(
    'a stop the app did not run reads the review through the engine',
    (tester) async {
      final pair = _pair(status: SyncPairStatus.error);
      await tester.runAsync(() async {
        await pairs.save(pair.copyWith(lastRunId: 'run-1'));
        await pairs.saveRun(
          SyncRun(
            id: 'run-1',
            pairId: pair.id,
            // A scheduled run the Go scheduler started: its own stats carry no
            // review block here, so the pair page loads the saved file.
            triggerType: 'scheduled',
            mode: pair.mode,
            status: SyncRunStatus.failed,
            startedAt: DateTime(2026, 12, 16, 9, 40),
            finishedAt: DateTime(2026, 12, 16, 9, 41),
            statsJson: '{}',
            errorMessage:
                'SOURCE_EMPTY: source folder is empty; nothing was changed',
          ),
        );
      });
      runner.loadedReview = SyncEmptySideReview.fromJson(
        Map<String, dynamic>.from(_review(id: 'bb22cc33dd44ee55', count: 7)),
      );

      await pumpDetail(tester, pair);
      await _waitFor(
        tester,
        () => find.text('“Edits” is empty').evaluate().isNotEmpty,
      );
      await tester.tap(find.text('REVIEW'));
      await tester.pumpAndSettle();

      expect(find.text('Delete 7 files?'), findsOneWidget);
      expect(find.text('Edits/IMG_0412.jpg'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await settle(tester);
    },
  );

  testWidgets('the desktop side panel carries the same REVIEW sheet', (
    tester,
  ) async {
    final pair = _pair(status: SyncPairStatus.error);
    await tester.runAsync(() async {
      await seedStop(pair, review: _review());
    });
    await pumpDetail(tester, pair, size: const Size(1368, 856));
    await _waitFor(tester, () => find.text('REVIEW').evaluate().isNotEmpty);
    await tester.tap(find.text('REVIEW'));
    await tester.pumpAndSettle();

    expect(find.byKey(toneSidePanelKey), findsOneWidget);
    expect(find.text('Delete 312 files?'), findsOneWidget);
    expect(find.text('Show all 312 files'), findsOneWidget);
    expect(find.text('DELETE THESE FILES'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await settle(tester);
  });

  testWidgets('a double tap on Confirm sends one run and keeps the page', (
    tester,
  ) async {
    final pair = _pair(status: SyncPairStatus.error);
    await tester.runAsync(() async {
      await seedStop(pair, review: _review());
    });
    await pumpDetail(tester, pair);
    await _waitFor(tester, () => find.text('REVIEW').evaluate().isNotEmpty);
    await tester.tap(find.text('REVIEW'));
    await tester.pumpAndSettle();

    // The sheet is still animating out after the first tap: the second tap
    // must neither start a second run nor pop the pair page behind it.
    await tester.tap(find.text('DELETE THESE FILES'), warnIfMissed: false);
    await tester.pump();
    await tester.tap(find.text('DELETE THESE FILES'), warnIfMissed: false);
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();

    expect(runner.starts, hasLength(1));
    expect(find.text('Two-way · Sync stopped'), findsOneWidget);
    expect(find.text('“Edits” is empty'), findsOneWidget);
    await settle(tester);
  });

  testWidgets('Try again on the stopped card sends no confirm id', (
    tester,
  ) async {
    final pair = _pair(status: SyncPairStatus.error);
    await tester.runAsync(() async {
      await seedStop(pair, review: _review());
    });
    await pumpDetail(tester, pair);
    await _waitFor(tester, () => find.text('TRY AGAIN').evaluate().isNotEmpty);

    await tester.tap(find.text('TRY AGAIN'));
    await tester.pumpAndSettle();
    await _waitFor(tester, () => runner.starts.isNotEmpty);

    expect(runner.starts.single.confirmReviewId, isNull);
    expect(runner.starts.single.dryRun, isFalse);
    await settle(tester);
  });

  testWidgets('Run now and Dry run on a stopped pair send no confirm id', (
    tester,
  ) async {
    final pair = _pair(status: SyncPairStatus.error);
    await tester.runAsync(() async {
      await seedStop(pair, review: _review());
    });
    await pumpDetail(tester, pair, size: const Size(1368, 856));
    await _waitFor(tester, () => find.text('RUN NOW').evaluate().isNotEmpty);

    await tester.tap(find.text('RUN NOW'));
    await tester.pumpAndSettle();
    await _waitFor(tester, () => runner.starts.length == 1);
    expect(runner.starts.single.confirmReviewId, isNull);

    await tester.tap(find.text('DRY RUN'));
    await tester.pumpAndSettle();
    await _waitFor(tester, () => runner.starts.length == 2);
    expect(runner.starts.last.dryRun, isTrue);
    expect(runner.starts.last.confirmReviewId, isNull);
    await settle(tester);
  });

  testWidgets('a newer stop while the sheet is open blocks the stale confirm', (
    tester,
  ) async {
    final pair = _pair(status: SyncPairStatus.error);
    await tester.runAsync(() async {
      await seedStop(pair, review: _review());
    });
    await pumpDetail(tester, pair);
    await _waitFor(tester, () => find.text('REVIEW').evaluate().isNotEmpty);
    await tester.tap(find.text('REVIEW'));
    await tester.pumpAndSettle();
    expect(find.text('Delete 312 files?'), findsOneWidget);

    // The confirm kept files and stopped again with a new
    // review while the sheet was still open.
    await tester.runAsync(() async {
      await pairs.saveRun(
        SyncRun(
          id: 'run-2',
          pairId: pair.id,
          mode: pair.mode,
          status: SyncRunStatus.failed,
          startedAt: DateTime(2026, 12, 16, 9, 50),
          finishedAt: DateTime(2026, 12, 16, 9, 51),
          statsJson: jsonEncode({
            'review': _review(id: 'aa11bb22cc33dd44', count: 5),
          }),
          errorMessage:
              'SOURCE_EMPTY: source folder is empty; nothing was changed',
        ),
      );
    });

    await tester.tap(find.text('DELETE THESE FILES'));
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump();

    // The stale id never reaches the engine; the page shows the new list.
    expect(runner.starts, isEmpty);
    expect(find.text('Delete 312 files?'), findsNothing);
    expect(find.text('“Edits” is empty'), findsOneWidget);
    await tester.tap(find.text('REVIEW'));
    await tester.pumpAndSettle();
    expect(find.text('Delete 5 files?'), findsOneWidget);
    expect(runner.starts, isEmpty);
    await settle(tester);
  });

  testWidgets('a loadReview failure falls back to the run’s own review', (
    tester,
  ) async {
    final pair = _pair(status: SyncPairStatus.error);
    await tester.runAsync(() async {
      await pairs.save(pair.copyWith(lastRunId: 'run-1'));
      await pairs.saveRun(
        SyncRun(
          id: 'run-1',
          pairId: pair.id,
          triggerType: 'scheduled',
          mode: pair.mode,
          status: SyncRunStatus.failed,
          startedAt: DateTime(2026, 12, 16, 9, 40),
          finishedAt: DateTime(2026, 12, 16, 9, 41),
          statsJson: jsonEncode({'review': _review()}),
          errorMessage:
              'SOURCE_EMPTY: source folder is empty; nothing was changed',
        ),
      );
    });
    runner.loadReviewError = StateError('no app storage');

    await pumpDetail(tester, pair);
    await _waitFor(
      tester,
      () => find.text('“Edits” is empty').evaluate().isNotEmpty,
    );
    await tester.tap(find.text('REVIEW'));
    await tester.pumpAndSettle();

    expect(find.text('Delete 312 files?'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await settle(tester);
  });

  testWidgets('a stale review file never replaces the newest stop’s review', (
    tester,
  ) async {
    final pair = _pair(status: SyncPairStatus.error);
    await tester.runAsync(() async {
      await pairs.save(pair.copyWith(lastRunId: 'run-1'));
      await pairs.saveRun(
        SyncRun(
          id: 'run-1',
          pairId: pair.id,
          triggerType: 'scheduled',
          mode: pair.mode,
          status: SyncRunStatus.failed,
          startedAt: DateTime(2026, 12, 16, 9, 40),
          finishedAt: DateTime(2026, 12, 16, 9, 41),
          statsJson: jsonEncode({
            'review': _review(id: 'aa11bb22cc33dd44', count: 5),
          }),
          errorMessage:
              'SOURCE_EMPTY: source folder is empty; nothing was changed',
        ),
      );
    });
    // The file on disk belongs to an older stop of another kind of list.
    runner.loadedReview = SyncEmptySideReview.fromJson(
      Map<String, dynamic>.from(_review(id: 'old00112233445566', count: 312)),
    );

    await pumpDetail(tester, pair);
    await _waitFor(
      tester,
      () => find.text('“Edits” is empty').evaluate().isNotEmpty,
    );
    await tester.tap(find.text('REVIEW'));
    await tester.pumpAndSettle();

    expect(find.text('Delete 5 files?'), findsOneWidget);
    expect(find.text('Delete 312 files?'), findsNothing);
    await settle(tester);
  });

  testWidgets('both sides empty finishes Up to date with no REVIEW', (
    tester,
  ) async {
    final pair = _pair(status: SyncPairStatus.error);
    await tester.runAsync(() async {
      // An older empty-side stop, then a run that found both sides empty
      // and finished as a normal success.
      await pairs.save(
        pair.copyWith(status: SyncPairStatus.idle, lastRunId: 'run-2'),
      );
      await pairs.saveRun(
        SyncRun(
          id: 'run-1',
          pairId: pair.id,
          mode: pair.mode,
          status: SyncRunStatus.failed,
          startedAt: DateTime(2026, 12, 16, 9, 40),
          finishedAt: DateTime(2026, 12, 16, 9, 41),
          statsJson: jsonEncode({'review': _review()}),
          errorMessage:
              'SOURCE_EMPTY: source folder is empty; nothing was changed',
        ),
      );
      await pairs.saveRun(
        SyncRun(
          id: 'run-2',
          pairId: pair.id,
          mode: pair.mode,
          status: SyncRunStatus.success,
          startedAt: DateTime(2026, 12, 16, 9, 50),
          finishedAt: DateTime(2026, 12, 16, 9, 51),
          statsJson: '{}',
        ),
      );
    });

    await pumpDetail(tester, pair);
    await _waitFor(
      tester,
      () => find.text('Two-way · Up to date').evaluate().isNotEmpty,
    );

    expect(find.text('“Edits” is empty'), findsNothing);
    expect(find.text('REVIEW'), findsNothing);
    expect(find.text('Nothing was deleted.'), findsNothing);
    expect(find.text('Last run · Succeeded'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await settle(tester);
  });
}
