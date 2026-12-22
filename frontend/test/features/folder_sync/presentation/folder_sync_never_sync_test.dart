
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart' hide Connection;
import 'package:syncter/src/core/ignore/exclude_rules.dart';
import 'package:syncter/src/core/ignore/ignore_detection_service.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_ignore_rules_card.dart';
import 'package:syncter/src/features/connections/data/connection_service.dart';
import 'package:syncter/src/features/connections/domain/connection.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/folder_sync/application/folder_sync_runner.dart';
import 'package:syncter/src/features/folder_sync/application/folder_sync_scheduler.dart';
import 'package:syncter/src/features/folder_sync/data/folder_sync_metadata_sync_service.dart';
import 'package:syncter/src/features/folder_sync/data/sync_pair_service.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_endpoint.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_enums.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_pair.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_run.dart';
import 'package:syncter/src/features/folder_sync/presentation/folder_sync_pair_edit_screen.dart';

class _UnusedRepositories implements RepositoryConfigService {
  @override
  Future<List<RepositoryConfig>> getRepositories() async => const [];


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

class _FixedConnections extends ConnectionService {
  _FixedConnections(super.database, this.connections);

  final List<Connection> connections;

  @override
  Future<List<Connection>> getAllConnections() async => connections;

  @override
  Future<Connection?> getConnection(String id) async {
    for (final connection in connections) {
      if (connection.id == id) return connection;
    }
    return null;
  }
}

class _RecordingRunner extends FolderSyncRunner {
  _RecordingRunner({required super.pairs})
    : super(
        connections: _UnusedConnections(),
        repositories: _UnusedRepositories(),
      );

  @override
  Future<SyncRun> start(
    String pairId, {
    bool dryRun = false,
    String trigger = 'manual',
    bool resync = false,
    String resyncMode = 'newer',
    String? confirmReviewId,
  }) async {
    return SyncRun(
      id: 'run-$pairId',
      pairId: pairId,
      mode: SyncMode.copy,
      startedAt: DateTime.now(),
    );
  }
}

class _UnusedConnections implements ConnectionService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoopScheduler extends FolderSyncScheduler {
  _NoopScheduler({required super.pairs, required super.runner});

  @override
  Future<void> refresh() async {}
}

class _FakeDetection implements IgnoreDetectionService {
  _FakeDetection([this.result = const IgnoreDetectionResult.empty()]);

  IgnoreDetectionResult result;

  @override
  Future<IgnoreDetectionResult> detectPaths(
    List<String> paths, {
    bool recursive = false,
  }) async => result;

  @override
  Future<IgnoreDetectionResult> detectUploadedFiles(List<String> files) async =>
      result;
}

const _repository = RepositoryConfig(
  id: 'repo-1',
  name: 'Work files',
  path: '/backup/workfiles',
  type: 's3',
  remoteName: 'r2',
);

final _connection = Connection(
  id: 'connection-1',
  provider: 's3',
  displayName: 'Cloudflare R2',
  rcloneConfig: '{"type":"s3"}',
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

SyncPair _pair({ExcludeRules? rules}) => SyncPair(
  id: 'pair-1',
  repositoryId: _repository.id,
  name: 'Photo edits',
  sources: const [
    SyncEndpoint(
      kind: 'local',
      path: '/Users/me/Pictures/Edits',
      localPath: '/Users/me/Pictures/Edits',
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
  mode: SyncMode.twoWay,
  excludeRules: rules ?? const ExcludeRules.empty(),
  createdAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
);

ThemeData _theme() => AppThemeBuilder.build(
  preset: AppThemeCatalog.presets.first,
  brightness: Brightness.dark,
);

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

  Future<_FakeDetection> pumpEdit(
    WidgetTester tester, {
    required SyncPair pair,
    _FakeDetection? detection,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(600, 1600);
    addTearDown(tester.view.reset);
    final fake = detection ?? _FakeDetection();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          syncPairServiceProvider.overrideWithValue(pairs),
          connectionServiceProvider.overrideWithValue(
            _FixedConnections(database, [_connection]),
          ),
          folderSyncRunnerProvider.overrideWithValue(runner),
          repositoryConfigServiceProvider.overrideWithValue(
            _UnusedRepositories(),
          ),
          folderSyncSchedulerProvider.overrideWithValue(
            _NoopScheduler(pairs: pairs, runner: runner),
          ),
          folderSyncMetadataSyncServiceProvider.overrideWithValue(
            _NoopMetadata(),
          ),
          excludePatternCheckProvider.overrideWithValue((_) async => true),
          ignoreDetectionServiceProvider.overrideWithValue(fake),
        ],
        child: MaterialApp(
          theme: _theme(),
          home: FolderSyncPairEditScreen(
            repository: _repository,
            pair: pair,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return fake;
  }

  testWidgets('Never sync lists the pair rules with the quiet note', (
    tester,
  ) async {
    await pumpEdit(
      tester,
      pair: _pair(
        rules: const ExcludeRules(
          entries: [
            ExcludeEntry.path('/Users/me/Videos/raw'),
            ExcludeEntry.pattern('*.tmp'),
            ExcludeEntry.pattern('node_modules'),
          ],
        ),
      ),
    );
    expect(find.text('NEVER SYNC'), findsOneWidget);
    expect(find.text('/Users/me/Videos/raw'), findsOneWidget);
    expect(find.text('*.tmp'), findsOneWidget);
    expect(find.text('node_modules'), findsOneWidget);
    expect(
      find.text('.syncterignore files are always followed.'),
      findsOneWidget,
    );
    expect(find.text('How it works'), findsOneWidget);
    // Filters (one rclone rule per line) stays beside Never sync.
    expect(find.text('Filters (one rclone rule per line)'), findsOneWidget);
  });

  testWidgets('switches appear only when detection finds the file', (
    tester,
  ) async {
    await pumpEdit(tester, pair: _pair());
    expect(find.text('Follow .gitignore rules'), findsNothing);
    expect(find.text('Follow .stignore rules'), findsNothing);

    await pumpEdit(
      tester,
      pair: _pair(),
      detection: _FakeDetection(
        const IgnoreDetectionResult(hasStignore: true),
      ),
    );
    expect(find.text('Follow .stignore rules'), findsOneWidget);
    expect(find.text('Follow .gitignore rules'), findsNothing);
  });

  testWidgets('removing an entry restores it on Undo, and Save writes rules', (
    tester,
  ) async {
    final pair = _pair(
      rules: const ExcludeRules(
        entries: [
          ExcludeEntry.pattern('*.tmp'),
          ExcludeEntry.pattern('node_modules'),
        ],
      ),
    );
    await pairs.save(pair);
    await pumpEdit(tester, pair: pair);

    await tester.tap(find.byTooltip('Remove *.tmp'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('*.tmp'), findsNothing);
    expect(find.text('Removed *.tmp'), findsOneWidget);

    await tester.tap(find.text('UNDO'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('*.tmp'), findsOneWidget);

    await tester.tap(find.byTooltip('Remove *.tmp'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.ensureVisible(find.byKey(folderSyncSavePairKey));
    await tester.tap(find.byKey(folderSyncSavePairKey));
    await tester.pumpAndSettle();
    final saved = await pairs.get('pair-1');
    expect(
      saved!.excludeRules.entries,
      const [ExcludeEntry.pattern('node_modules')],
    );
  });

  testWidgets('Add path → Type a pattern adds it to the pair form', (
    tester,
  ) async {
    await pumpEdit(tester, pair: _pair());
    await tester.tap(find.text('Add path'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Type a pattern'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'build/**');
    await tester.pump();
    await tester.tap(find.text('ADD'));
    await tester.pumpAndSettle();
    expect(find.text('build/**'), findsOneWidget);
  });

  testWidgets('follow switches tick into the pair form and save with it', (
    tester,
  ) async {
    final pair = _pair();
    await pairs.save(pair);
    await pumpEdit(
      tester,
      pair: pair,
      detection: _FakeDetection(
        const IgnoreDetectionResult(hasStignore: true),
      ),
    );
    await tester.tap(find.text('Follow .stignore rules'));
    await tester.pump();
    await tester.ensureVisible(find.byKey(folderSyncSavePairKey));
    await tester.tap(find.byKey(folderSyncSavePairKey));
    await tester.pumpAndSettle();
    expect((await pairs.get('pair-1'))!.excludeRules.followStignore, isTrue);
  });

  testWidgets('Never sync section holds at 320 px with 1.3x text', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 1200);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          syncPairServiceProvider.overrideWithValue(pairs),
          connectionServiceProvider.overrideWithValue(
            _FixedConnections(database, [_connection]),
          ),
          folderSyncRunnerProvider.overrideWithValue(runner),
          repositoryConfigServiceProvider.overrideWithValue(
            _UnusedRepositories(),
          ),
          folderSyncSchedulerProvider.overrideWithValue(
            _NoopScheduler(pairs: pairs, runner: runner),
          ),
          folderSyncMetadataSyncServiceProvider.overrideWithValue(
            _NoopMetadata(),
          ),
          ignoreDetectionServiceProvider.overrideWithValue(
            _FakeDetection(
              const IgnoreDetectionResult(
                hasGitignore: true,
                hasStignore: true,
              ),
            ),
          ),
        ],
        child: MaterialApp(
          theme: _theme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.3)),
            child: child!,
          ),
          home: FolderSyncPairEditScreen(
            repository: _repository,
            pair: _pair(
              rules: const ExcludeRules(
                entries: [
                  ExcludeEntry.path('/Users/me/Pictures/Edits/raw'),
                  ExcludeEntry.pattern('node_modules'),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ToneIgnoreRulesCard), findsOneWidget);
  });
}
