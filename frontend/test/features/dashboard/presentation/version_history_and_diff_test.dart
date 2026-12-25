import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/ffi/selected_repository_session.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_skeleton.dart';
import 'package:syncter/src/core/widgets/tone/tone_tokens.dart';
import 'package:syncter/src/features/backup/application/backup_plan_provider.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/application/storage_check.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/dashboard/domain/snapshot_group.dart';
import 'package:syncter/src/features/dashboard/domain/snapshot_summary.dart';
import 'package:syncter/src/features/dashboard/presentation/activity_screen.dart'
    show ActivityFeedItem, activityFeedProvider;
import 'package:syncter/src/features/dashboard/presentation/snapshot_diff_screen.dart';
import 'package:syncter/src/features/dashboard/presentation/version_history_screen.dart';
import 'package:syncter/src/features/sync/domain/sync_types.dart';

import '../../../support/text_fit.dart';

const _repository = RepositoryConfig(
  id: 'local-repository',
  name: 'MacBook Pro',
  path: '/Users/maa/Backups',
);

final _snapshots = [
  SnapshotSummary(
    id: 'snapshot-new',
    time: DateTime(2026, 12, 14, 9, 41),
    paths: const ['/Users/maa/Pictures'],
    hostname: 'MacBook Pro',
    tags: const ['work'],
  ),
  SnapshotSummary(
    id: 'snapshot-old',
    time: DateTime(2026, 12, 13, 18, 20),
    paths: const ['/Users/maa/Pictures'],
    hostname: 'MacBook Pro',
    tags: const ['photos'],
  ),
];

class _DiffRepo implements FFIRepository {
  @override
  Future<Map<String, dynamic>> diffSnapshots({
    required String snapshotId1,
    required String snapshotId2,
    required String backupId,
  }) async => {
    'changes': [
      {'path': '/Users/maa/Pictures/IMG_1.jpg', 'modifier': '+'},
    ],
    'stats': {
      'changed_files': 1,
      'added': {'files': 1, 'bytes': 500},
      'removed': {'files': 0, 'bytes': 0},
    },
  };

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Facade implements SelectedRepositorySessionFacade {
  _Facade([this.repo]);

  final FFIRepository? repo;
  int connects = 0;

  @override
  Future<ConnectedSelectedRepository> connectRepository(
    RepositoryConfig repository, {
    String? serializedRemoteConfig,
  }) async {
    connects++;
    return ConnectedSelectedRepository(
      repository: repository,
      ffiRepository: repo ?? _DiffRepo(),
      effectiveRemote: 'local',
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ManyDiffRepo implements FFIRepository {
  @override
  Future<Map<String, dynamic>> diffSnapshots({
    required String snapshotId1,
    required String snapshotId2,
    required String backupId,
  }) async => {
    'changes': [
      for (var i = 1; i <= 12; i++) {'path': '/p/$i.txt', 'modifier': '+'},
    ],
    'stats': {
      'changed_files': 12,
      'added': {'files': 12, 'bytes': 1200},
      'removed': {'files': 0, 'bytes': 0},
    },
  };

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _PendingDiffRepo implements FFIRepository {
  _PendingDiffRepo(this.pending);

  final Completer<Map<String, dynamic>> pending;

  @override
  Future<Map<String, dynamic>> diffSnapshots({
    required String snapshotId1,
    required String snapshotId2,
    required String backupId,
  }) => pending.future;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ErrorDiffRepo implements FFIRepository {
  @override
  Future<Map<String, dynamic>> diffSnapshots({
    required String snapshotId1,
    required String snapshotId2,
    required String backupId,
  }) async => throw Exception('boom');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await loadToneTestFonts();
  });

  testWidgets('the list follows the backup in every grouping', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    SnapshotSummary version(String id, int day) => SnapshotSummary(
      id: id,
      time: DateTime(2026, 12, day, 9),
      paths: const ['/Users/maa/Pictures'],
      hostname: 'MacBook Pro',
      tags: const ['work'],
    );
    final deleted = version('deleted', 13);
    final kept = version('kept', 14);
    final added = version('added', 15);
    for (final groupBy in SnapshotGroupBy.values) {
      for (final (stored, days) in [
        ([added, kept], {15, 14}),
        (<SnapshotSummary>[], <int>{}),
      ]) {
        final database = AppDatabase.test(NativeDatabase.memory());
        final group = SnapshotGroup.groupSnapshots([
          kept,
          deleted,
        ], groupBy: groupBy).last;
        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: [
              appDatabaseProvider.overrideWithValue(database),
              selectedRepositorySessionFacadeProvider.overrideWithValue(
                _Facade(),
              ),
              repositorySnapshotsProvider(_repository)
                  .overrideWith((ref) async => stored),
            ],
            child: MaterialApp(
              home: VersionHistoryScreen(
                repository: _repository,
                group: group,
                groupBy: groupBy,
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        // A list of single versions keeps its one version, which is deleted.
        final want = groupBy == SnapshotGroupBy.none ? <int>{} : days;
        expect(tester.takeException(), isNull);
        for (final day in [13, 14, 15]) {
          expect(
            find.textContaining('Dec $day'),
            want.contains(day) ? findsWidgets : findsNothing,
            reason: '$groupBy, Dec $day, stored $days',
          );
        }
        expect(
          find.text('No versions'),
          want.isEmpty ? findsOneWidget : findsNothing,
        );
        await tester.pumpWidget(const SizedBox());
        await database.close();
      }
    }
  });

  testWidgets('shows the loading skeleton while versions load', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final database = AppDatabase.test(NativeDatabase.memory());
    addTearDown(database.close);
    final completer = Completer<List<SnapshotSummary>>();
    final group = SnapshotGroup.groupSnapshots(_snapshots).first;
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        repositorySnapshotsProvider(_repository)
            .overrideWith((ref) => completer.future),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppThemeBuilder.build(
            preset: AppThemeCatalog.presets.first,
            brightness: Brightness.dark,
          ),
          home: VersionHistoryScreen(repository: _repository, group: group),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(ToneSkeleton), findsWidgets);

    completer.complete(_snapshots);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(ToneSkeleton), findsNothing);
    expect(find.textContaining('Dec 14'), findsWidgets);
    expect(find.text('Manage'), findsOneWidget);
  });

  testWidgets('Manage and dates fit 320 px at 1.3x text', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 800);
    addTearDown(tester.view.reset);
    final database = AppDatabase.test(NativeDatabase.memory());
    addTearDown(database.close);
    final group = SnapshotGroup.groupSnapshots(_snapshots).first;
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        repositorySnapshotsProvider(_repository)
            .overrideWith((ref) async => _snapshots),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppThemeBuilder.build(
            preset: AppThemeCatalog.presets.first,
            brightness: Brightness.dark,
          ),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.3)),
            child: child!,
          ),
          home: VersionHistoryScreen(repository: _repository, group: group),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.takeException(), isNull);
    expect(find.text('Manage'), findsOneWidget);
    expectNoEllipsizedText(tester, context: 'version history');
  });

  testWidgets('sidebar Backup card shows its facts', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        selectedRepositorySessionFacadeProvider.overrideWithValue(_Facade()),
        repositoryStatsProvider(_repository).overrideWith(
          (ref) async => const DashboardStats(
            totalSnapshots: 12,
            totalSizeBytes: 26424115712,
            daysSinceLastBackup: 0,
            totalFileCount: 2870,
            compressionSpaceSaving: 68,
            statsLoaded: true,
          ),
        ),
        activityFeedProvider(_repository)
            .overrideWith((ref) async => const <ActivityFeedItem>[]),
        backupPolicyProvider(_repository.id)
            .overrideWith((ref) async => const SyncPolicy()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppThemeBuilder.build(
            preset: AppThemeCatalog.presets.first,
            brightness: Brightness.dark,
          ),
          home: SnapshotDiffScreen(
            repository: _repository,
            snapshotOld: _snapshots[1],
            snapshotNew: _snapshots[0],
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('VERSIONS COMPARED'), findsOneWidget);
    expect(find.text('Versions'), findsOneWidget);
    expect(find.text('Last backup'), findsOneWidget);
    expect(find.text('Size'), findsOneWidget);
    expect(find.text('Saved'), findsOneWidget);
    expect(find.text('68%'), findsOneWidget);
  });

  Future<void> pumpHistory(
    WidgetTester tester, {
    required FFIRepository repo,
    List<SnapshotSummary>? snapshots,
    bool desktop = true,
    int unreadable = 0,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = desktop
        ? const Size(1440, 900)
        : const Size(390, 844);
    addTearDown(tester.view.reset);
    final db = AppDatabase.test(NativeDatabase.memory());
    addTearDown(db.close);
    final list = snapshots ?? _snapshots;
    final group = SnapshotGroup.groupSnapshots(list).first;
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        selectedRepositorySessionFacadeProvider.overrideWithValue(
          _Facade(repo),
        ),
        repositorySnapshotsProvider(_repository)
            .overrideWith((ref) async => list),
        activityFeedProvider(_repository)
            .overrideWith((ref) async => const <ActivityFeedItem>[]),
        backupPolicyProvider(_repository.id)
            .overrideWith((ref) async => const SyncPolicy()),
      ],
    );
    if (unreadable > 0) {
      container
          .read(storageCheckProvider(_repository.id).notifier)
          .passed(unreadable: unreadable);
    }
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppThemeBuilder.build(
            preset: AppThemeCatalog.presets.first,
            brightness: Brightness.dark,
          ),
          home: VersionHistoryScreen(repository: _repository, group: group),
        ),
      ),
    );
    await tester.pump();
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  testWidgets(
    'right list shows the selected version diff and Manage is accent',
    (tester) async {
      await pumpHistory(tester, repo: _DiffRepo());
      expect(find.text('/Users/maa/Pictures/IMG_1.jpg'), findsOneWidget);
      final manage = tester.widget<Text>(find.text('Manage'));
      expect(manage.style?.color, ToneRole.device.accent(Brightness.dark));
      expect(manage.style?.fontWeight, FontWeight.w600);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 100));
    },
  );

  testWidgets('versions that cannot be read are named under the list', (
    tester,
  ) async {
    await pumpHistory(tester, repo: _DiffRepo(), desktop: false, unreadable: 2);
    expect(
      find.text(
        "2 versions of this backup can't be read, so they are not listed.",
      ),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('oldest version shows its folders without a diff', (
    tester,
  ) async {
    final only = [_snapshots[0]];
    final facade = _Facade(_DiffRepo());
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.reset);
    final db = AppDatabase.test(NativeDatabase.memory());
    addTearDown(db.close);
    final group = SnapshotGroup.groupSnapshots(only).first;
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        selectedRepositorySessionFacadeProvider.overrideWithValue(facade),
        repositorySnapshotsProvider(_repository)
            .overrideWith((ref) async => only),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppThemeBuilder.build(
            preset: AppThemeCatalog.presets.first,
            brightness: Brightness.dark,
          ),
          home: VersionHistoryScreen(repository: _repository, group: group),
        ),
      ),
    );
    await tester.pump();
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(find.text('/Users/maa/Pictures'), findsWidgets);
    expect(facade.connects, 0);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('file list shows loading then the diff', (tester) async {
    final pending = Completer<Map<String, dynamic>>();
    await pumpHistory(tester, repo: _PendingDiffRepo(pending));
    expect(find.byType(ToneSkeleton), findsOneWidget);
    pending.complete({
      'changes': [
        {'path': '/p/done.txt', 'modifier': '+'},
      ],
      'stats': {
        'changed_files': 1,
        'added': {'files': 1, 'bytes': 10},
        'removed': {'files': 0, 'bytes': 0},
      },
    });
    await tester.pump();
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(find.text('/p/done.txt'), findsOneWidget);
    expect(find.byType(ToneSkeleton), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('file list shows the error state', (tester) async {
    await pumpHistory(tester, repo: _ErrorDiffRepo());
    expect(find.text('Could not compute diff'), findsOneWidget);
    expect(
      find.text('The versions could not be compared. Try again.'),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('file list caps at 10 and expands', (tester) async {
    await pumpHistory(tester, repo: _ManyDiffRepo());
    for (var i = 1; i <= 10; i++) {
      expect(find.text('/p/$i.txt'), findsOneWidget);
    }
    expect(find.text('/p/11.txt'), findsNothing);
    expect(find.text('Show all 12 files'), findsOneWidget);
    await tester.ensureVisible(find.text('Show all 12 files'));
    await tester.pump();
    await tester.tap(find.text('Show all 12 files'));
    await tester.pump();
    expect(find.text('/p/12.txt'), findsOneWidget);
    expect(find.text('Show fewer'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('Compare caps a long change list with the same show more row', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        selectedRepositorySessionFacadeProvider.overrideWithValue(
          _Facade(_ManyDiffRepo()),
        ),
        repositoryStatsProvider(_repository).overrideWith(
          (ref) async => const DashboardStats(
            totalSnapshots: 12,
            totalSizeBytes: 26424115712,
            daysSinceLastBackup: 0,
            totalFileCount: 2870,
            compressionSpaceSaving: 68,
            statsLoaded: true,
          ),
        ),
        activityFeedProvider(_repository)
            .overrideWith((ref) async => const <ActivityFeedItem>[]),
        backupPolicyProvider(_repository.id)
            .overrideWith((ref) async => const SyncPolicy()),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppThemeBuilder.build(
            preset: AppThemeCatalog.presets.first,
            brightness: Brightness.dark,
          ),
          home: SnapshotDiffScreen(
            repository: _repository,
            snapshotOld: _snapshots[1],
            snapshotNew: _snapshots[0],
          ),
        ),
      ),
    );
    await tester.pump();
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(find.text('/p/10.txt'), findsOneWidget);
    expect(find.text('/p/11.txt'), findsNothing);
    expect(find.text('Show all 12 files'), findsOneWidget);
    await tester.ensureVisible(find.text('Show all 12 files'));
    await tester.pump();
    await tester.tap(find.text('Show all 12 files'));
    await tester.pump();
    expect(find.text('/p/12.txt'), findsOneWidget);
    expect(find.text('Show fewer'), findsOneWidget);
  });

  testWidgets('leaving while the diff loads ignores the late result', (
    tester,
  ) async {
    final pending = Completer<Map<String, dynamic>>();
    await pumpHistory(tester, repo: _PendingDiffRepo(pending));
    await tester.pumpWidget(const SizedBox.shrink());
    pending.complete({
      'changes': [
        {'path': '/p/late.txt', 'modifier': '+'},
      ],
      'stats': {
        'changed_files': 1,
        'added': {'files': 1, 'bytes': 10},
        'removed': {'files': 0, 'bytes': 0},
      },
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.takeException(), isNull);
    expect(find.text('/p/late.txt'), findsNothing);
  });
}
