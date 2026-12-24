import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart'
    hide Connection, SyncJob;
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/ignore/ignore_detection_service.dart';
import 'package:syncter/src/core/ignore/ignore_problem.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_row.dart';
import 'package:syncter/src/features/connections/data/connection_service.dart';
import 'package:syncter/src/features/connections/domain/connection.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/folder_sync/data/sync_pair_service.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_endpoint.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_enums.dart' as fs;
import 'package:syncter/src/features/folder_sync/domain/sync_pair.dart';
import 'package:syncter/src/features/folder_sync/presentation/folder_sync_pair_edit_screen.dart';
import 'package:syncter/src/features/sync/domain/sync_types.dart'
    show SyncJob, SyncJobStatus, SyncMode;
import 'package:syncter/src/features/sync/presentation/sync_activity_section.dart';

SyncJob _job({
  SyncJobStatus status = SyncJobStatus.done,
  List<IgnoreProblem> problems = const [],
  int skippedCount = 0,
  List<BackupPathIssue> skipped = const [],
  String? pairId,
  SyncMode syncMode = SyncMode.twoWay,
}) => SyncJob(
  id: 'job-1',
  repositoryId: 'repo-1',
  pairId: pairId,
  syncMode: syncMode,
  triggerType: 'scheduled',
  status: status,
  startedAt: DateTime(2026, 12, 16, 9, 41),
  finishedAt: DateTime(2026, 12, 16, 9, 41),
  skippedCount: skippedCount,
  skipped: skipped,
  ignoreProblems: problems,
);

Future<void> _pump(WidgetTester tester, SyncJob job) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.dark,
        ),
        home: Scaffold(
          body: SizedBox(width: 342, child: SyncJobRow(job: job)),
        ),
      ),
    ),
    duration: Duration.zero,
  );
  await tester.pump();
}

void main() {
  testWidgets(
    'a finished run with ignore problems reads Completed with warnings',
    (tester) async {
      await _pump(
        tester,
        _job(
          problems: const [
            IgnoreProblem(
              file: '/Users/me/Pictures/Edits/.gitignore',
              kind: IgnoreProblemKind.invalidLine,
              line: 3,
            ),
          ],
        ),
      );
      // The trigger title stays; the status line is the muted
      // caption and the amber meaning lives in the row's tile.
      expect(find.text('Two-way · Scheduled'), findsOneWidget);
      expect(find.text('Completed with warnings'), findsOneWidget);
      expect(find.text('Completed'), findsNothing);
      final statusFinder = find.text('Completed with warnings');
      final status = tester.widget<Text>(statusFinder);
      expect(status.style?.color, tester.element(statusFinder).mono.muted);
      expect(status.style?.fontSize, 12.5);
      expect(status.style?.fontWeight, FontWeight.w400);
      expect(tester.widget<ToneListRow>(find.byType(ToneListRow)).height, 64);
    },
  );

  testWidgets('a clean run keeps Completed in seconds', (tester) async {
    await _pump(tester, _job());
    expect(find.text('Completed with warnings'), findsNothing);
    expect(find.textContaining('Completed'), findsOneWidget);
  });

  testWidgets('tapping the warning row lists skipped and ignore files', (
    tester,
  ) async {
    await _pump(
      tester,
      _job(
        problems: const [
          IgnoreProblem(
            file: '/Users/me/Pictures/Edits/.gitignore',
            kind: IgnoreProblemKind.invalidLine,
            line: 3,
          ),
          IgnoreProblem(
            file: '/Users/me/Pictures/Edits/.stignore',
            kind: IgnoreProblemKind.unreadable,
          ),
          IgnoreProblem(
            file: '/Users/me/Pictures/Edits/sub/.stignore',
            kind: IgnoreProblemKind.includeCycle,
            include: 'shared.ignore',
          ),
        ],
        skippedCount: 3,
        skipped: const [
          BackupPathIssue(
            path: '/Users/me/Work/Mail/Outlook.pst',
            reason: 'in_use',
          ),
        ],
      ),
    );
    await tester.tap(find.text('Completed with warnings'));
    await tester.pumpAndSettle();
    expect(find.text('Completed with warnings'), findsWidgets);
    expect(find.textContaining('The sync finished.'), findsOneWidget);
    expect(find.text('FILES SKIPPED'), findsOneWidget);
    expect(find.text('IGNORE FILES'), findsOneWidget);
    expect(find.text('Line 3 · This line can\'t be read'), findsOneWidget);
    expect(find.text("This file can't be read"), findsOneWidget);
    expect(find.text('Include “shared.ignore” loops back'), findsOneWidget);
    expect(find.text('Edit rules'), findsOneWidget);
  });

  testWidgets(
    'Edit rules on a folder sync job opens that pair editor at Never sync',
    (tester) async {
      final db = AppDatabase.test(NativeDatabase.memory());
      addTearDown(db.close);
      final pairs = SyncPairService(db);
      final pair = SyncPair(
        id: 'pair-1',
        repositoryId: 'repo-1',
        name: 'Photo edits',
        sources: const [
          SyncEndpoint(
            kind: 'local',
            path: '/Users/me/Pictures/Edits',
            localPath: '~/Pictures/Edits',
          ),
        ],
        destinations: const [
          SyncEndpoint(
            kind: 'remote',
            connectionId: 'connection-1',
            remoteName: 'r2',
            path: 'workfiles/photo-edits',
          ),
        ],
        mode: fs.SyncMode.twoWay,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      );
      await tester.runAsync(() => pairs.save(pair));
      const repository = RepositoryConfig(
        id: 'repo-1',
        name: 'Work files',
        path: '/backup/workfiles',
      );
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            syncPairServiceProvider.overrideWithValue(pairs),
            repositoriesProvider.overrideWith((ref) async => [repository]),
            connectionServiceProvider.overrideWithValue(_EmptyConnections(db)),
            ignoreDetectionServiceProvider.overrideWithValue(_NoDetection()),
          ],
          child: MaterialApp(
            theme: AppThemeBuilder.build(
              preset: AppThemeCatalog.presets.first,
              brightness: Brightness.dark,
            ),
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(24),
                child: SyncJobRow(
                  job: _job(
                    pairId: 'pair-1',
                    problems: const [
                      IgnoreProblem(
                        file: '/Users/me/Pictures/Edits/.stignore',
                        kind: IgnoreProblemKind.unreadable,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Completed with warnings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit rules'));
      await tester.pumpAndSettle();
      expect(find.byType(FolderSyncPairEditScreen), findsOneWidget);
      expect(find.text('Edit sync pair'), findsOneWidget);
      expect(find.text('NEVER SYNC'), findsWidgets);
    },
  );
}

class _EmptyConnections extends ConnectionService {
  _EmptyConnections(super.database);
  @override
  Future<List<Connection>> getAllConnections() async => const [];
}

class _NoDetection implements IgnoreDetectionService {
  @override
  Future<IgnoreDetectionResult> detectPaths(
    List<String> paths, {
    bool recursive = false,
  }) async => const IgnoreDetectionResult.empty();

  @override
  Future<IgnoreDetectionResult> detectUploadedFiles(List<String> files) async =>
      const IgnoreDetectionResult.empty();
}
