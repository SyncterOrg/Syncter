import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart' hide Connection;
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_field.dart';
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
import 'package:syncter/src/features/permissions/data/folder_permission_service.dart';
import 'package:syncter/src/features/permissions/data/storage_access_service.dart';
import 'package:syncter/src/features/permissions/domain/folder_access.dart';

import '../../../support/fake_storage_access.dart';

class _FixedRepositories implements RepositoryConfigService {
  const _FixedRepositories(this.repositories);

  final List<RepositoryConfig> repositories;

  @override
  Future<List<RepositoryConfig>> getRepositories() async => repositories;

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
    : super(connections: _UnusedConnections());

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

class _Folders extends FolderPermissionService {
  _Folders(super.database) : super(platform: TargetPlatform.iOS);

  int picks = 0;

  @override
  Future<Map<String, FolderAccessStatus>> statusAll() async => const {};

  @override
  Future<FolderAccessStatus?> pickFolder() async {
    picks++;
    return const FolderAccessStatus(
      path: '/private/Edits',
      state: FolderAccessState.ok,
      needsRepick: false,
    );
  }
}

class _SlowSavePairs extends SyncPairService {
  _SlowSavePairs(super.database);

  final Completer<void> gate = Completer<void>();

  @override
  Future<void> save(SyncPair pair) async {
    await gate.future;
    await super.save(pair);
  }
}

class _FailingSavePairs extends SyncPairService {
  _FailingSavePairs(super.database);

  @override
  Future<void> save(SyncPair pair) async {
    throw Exception('save failed');
  }
}

const _repository = RepositoryConfig(
  id: 'repo-1',
  name: 'Work files',
  path: '/backup/workfiles',
  type: 's3',
  remoteName: 'r2',
);

const _otherRepository = RepositoryConfig(
  id: 'repo-2',
  name: 'Laptop',
  path: 'team/laptop',
  type: 's3',
  remoteName: 'connection-1',
);

final _connection = Connection(
  id: 'connection-1',
  provider: 's3',
  displayName: 'Cloudflare R2',
  rcloneConfig: '{"type":"s3"}',
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

SyncPair _pair() => SyncPair(
  id: 'pair-1',
  repositoryId: _repository.id,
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
  mode: SyncMode.twoWay,
  createdAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
);

ThemeData _theme() => AppThemeBuilder.build(
  preset: AppThemeCatalog.presets.first,
  brightness: Brightness.dark,
);

Finder _fieldInput(String label) => find.descendant(
  of: find.byWidgetPredicate(
    (widget) => widget is ToneField && widget.label == label,
  ),
  matching: find.byType(TextField),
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

  Future<void> pumpEdit(
    WidgetTester tester, {
    SyncPair? pair,
    List<Connection>? connections,
    SyncPairService? service,
    List<Override> more = const [],
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(600, 1200);
    addTearDown(tester.view.reset);
    final pairService = service ?? pairs;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          syncPairServiceProvider.overrideWithValue(pairService),
          connectionServiceProvider.overrideWithValue(
            _FixedConnections(database, connections ?? [_connection]),
          ),
          folderSyncRunnerProvider.overrideWithValue(runner),
          repositoryConfigServiceProvider.overrideWithValue(
            const _FixedRepositories([_repository, _otherRepository]),
          ),
          folderSyncSchedulerProvider.overrideWithValue(
            _NoopScheduler(pairs: pairService, runner: runner),
          ),
          folderSyncMetadataSyncServiceProvider.overrideWithValue(
            _NoopMetadata(),
          ),
          ...more,
        ],
        child: MaterialApp(
          theme: _theme(),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => FolderSyncPairEditScreen(
                        repository: _repository,
                        pair: pair,
                      ),
                    ),
                  ),
                  child: const Text('Open editor'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open editor'));
    await tester.pumpAndSettle();
  }

  testWidgets('edit prefills the pair and saves it', (tester) async {
    final pair = _pair();
    await tester.runAsync(() => pairs.save(pair));
    await pumpEdit(tester, pair: pair);
    expect(find.text('Edit sync pair'), findsOneWidget);
    expect(
      tester.widget<TextField>(_fieldInput('Name')).controller!.text,
      'Photo edits',
    );
    await tester.enterText(_fieldInput('Name'), 'Photo edits 2');
    await tester.ensureVisible(find.byKey(folderSyncSavePairKey));
    await tester.tap(find.byKey(folderSyncSavePairKey));
    await tester.pump();
    await _waitFor(
      tester,
      () => find.text('Open editor').evaluate().isNotEmpty,
    );
    final saved = await tester.runAsync(() => pairs.get(pair.id));
    expect(saved!.name, 'Photo edits 2');
    expect(saved.mode, SyncMode.twoWay);
  });

  testWidgets('backend path source validates and saves', (tester) async {
    await pumpEdit(tester);
    await _waitFor(
      tester,
      () => find.text('Destination path').evaluate().isNotEmpty,
    );
    await tester.enterText(_fieldInput('Name'), 'Docs mirror');
    await tester.tap(find.text('Local folder'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Backend path').last);
    await tester.pumpAndSettle();
    await _waitFor(
      tester,
      () => find.text('Source path').evaluate().isNotEmpty,
    );
    await tester.enterText(_fieldInput('Source path'), 'src/docs');
    await tester.enterText(
      _fieldInput('Destination path'),
      '/backup/workfiles/sub',
    );
    await tester.ensureVisible(find.byKey(folderSyncSavePairKey));
    await tester.tap(find.byKey(folderSyncSavePairKey));
    await tester.pump();
    expect(
      find.text(
        'Choose a destination outside the backup storage path. Writing a '
        'working tree there can corrupt the backup.',
      ),
      findsOneWidget,
    );

    await tester.enterText(_fieldInput('Destination path'), 'mirrors/docs');
    await tester.tap(find.byKey(folderSyncSavePairKey));
    await tester.pump();
    await _waitFor(
      tester,
      () => find.text('Open editor').evaluate().isNotEmpty,
    );
    final stored = await tester.runAsync(() => pairs.all());
    expect(stored, hasLength(1));
    expect(stored!.single.name, 'Docs mirror');
    expect(stored.single.sources.single.kind, 'remote');
    expect(stored.single.sources.single.path, 'src/docs');
    expect(stored.single.destinations.single.path, 'mirrors/docs');
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a destination that holds another backup is refused', (
    tester,
  ) async {
    await tester.runAsync(() => pairs.save(_pair()));
    await pumpEdit(tester, pair: _pair());
    for (final path in ['/team/', 'team/laptop/docs', 'team/laptop']) {
      await tester.enterText(_fieldInput('Destination path'), path);
      await tester.ensureVisible(find.byKey(folderSyncSavePairKey));
      await tester.tap(find.byKey(folderSyncSavePairKey));
      await _waitFor(
        tester,
        () => find
            .textContaining('Choose a destination outside the backup storage')
            .evaluate()
            .isNotEmpty,
      );
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
    }
    final stored = await tester.runAsync(() => pairs.get('pair-1'));
    expect(stored!.destinations.single.path, 'workfiles/photo-edits');
  });

  testWidgets('a pair with other sides keeps them', (tester) async {
    final pair = _pair().copyWith(
      mode: SyncMode.copy,
      sources: const [
        SyncEndpoint(path: '/data/a', localPath: '/data/a'),
        SyncEndpoint(path: '/data/b', localPath: '/data/b'),
      ],
      destinations: const [
        SyncEndpoint(
          path: '/Volumes/Disk/copy',
          localPath: '/Volumes/Disk/copy',
        ),
      ],
    );
    await tester.runAsync(() => pairs.save(pair));
    await pumpEdit(tester, pair: pair);
    expect(find.text('/data/b'), findsOneWidget);
    expect(_fieldInput('Destination path'), findsNothing);
    await tester.enterText(_fieldInput('Name'), 'Two folders');
    // A run that ended since the editor opened is not undone by the save.
    await tester.runAsync(
      () => pairs.updateRunState(pair.id, SyncPairStatus.error, lastRunId: 'r'),
    );
    await tester.ensureVisible(find.byKey(folderSyncSavePairKey));
    await tester.tap(find.byKey(folderSyncSavePairKey));
    await tester.pump();
    await _waitFor(
      tester,
      () => find.text('Open editor').evaluate().isNotEmpty,
    );
    final saved = (await tester.runAsync(() => pairs.get(pair.id)))!;
    expect(saved.name, 'Two folders');
    expect(saved.sources, pair.sources);
    expect(saved.destinations, pair.destinations);
    expect(saved.status, SyncPairStatus.error);
    expect(saved.lastRunId, 'r');
  });

  testWidgets('each mode says what it does, and two-way asks for a side', (
    tester,
  ) async {
    final pair = _pair().copyWith(mode: SyncMode.copy, lastRunId: 'r');
    await tester.runAsync(() => pairs.save(pair));
    await pumpEdit(tester, pair: pair);
    for (final (chip, text) in [
      ('Mirror', 'only in the destination go to its trash'),
      ('Move', 'then removes them from this device'),
      ('Two-way', 'in both directions'),
    ]) {
      await tester.ensureVisible(find.text(chip));
      await tester.tap(find.text(chip));
      await tester.pump();
      expect(find.textContaining(text), findsOneWidget);
    }
    await tester.ensureVisible(find.byKey(folderSyncSavePairKey));
    await tester.tap(find.byKey(folderSyncSavePairKey));
    await tester.pump();
    await _waitFor(
      tester,
      () => find.text('Open editor').evaluate().isNotEmpty,
    );
    final saved = (await tester.runAsync(() => pairs.get(pair.id)))!;
    expect(saved.mode, SyncMode.twoWay);
    expect(saved.needsResync, isTrue);
  });

  testWidgets('Android without file access opens no folder picker', (
    tester,
  ) async {
    final storage = FakeStorageAccess();
    await pumpEdit(
      tester,
      more: [storageAccessServiceProvider.overrideWithValue(storage)],
    );
    await tester.tap(find.text('Choose'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(storage.requests, 1);
    expect(
      find.text('Allow file access for Syncter in Android settings.'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('an iPhone keeps access to the picked source', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final folders = _Folders(database);
    try {
      await pumpEdit(
        tester,
        more: [folderPermissionServiceProvider.overrideWithValue(folders)],
      );
      await tester.tap(find.text('Choose'));
      await tester.pumpAndSettle();
      expect(folders.picks, 1);
      expect(find.text('/private/Edits'), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('missing local source warns before saving', (tester) async {
    await pumpEdit(tester);
    await _waitFor(
      tester,
      () => find.text('Destination path').evaluate().isNotEmpty,
    );
    await tester.enterText(_fieldInput('Name'), 'Docs mirror');
    await tester.enterText(_fieldInput('Destination path'), 'mirrors/docs');
    await tester.ensureVisible(find.byKey(folderSyncSavePairKey));
    await tester.tap(find.byKey(folderSyncSavePairKey));
    await tester.pump();
    expect(find.text('Choose a local source folder.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('empty connections shows the connect state', (tester) async {
    await pumpEdit(tester, connections: const []);
    await _waitFor(
      tester,
      () => find.text('No backend connection').evaluate().isNotEmpty,
    );
    expect(
      find.text(
        'Add a cloud or remote backend in Connections first. The sync data '
        'path never uses Syncter cloud.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('save keeps its label while busy', (tester) async {
    final pair = _pair();
    await tester.runAsync(() => pairs.save(pair));
    final slow = _SlowSavePairs(database);
    await pumpEdit(tester, pair: pair, service: slow);
    await tester.ensureVisible(find.byKey(folderSyncSavePairKey));
    await tester.tap(find.byKey(folderSyncSavePairKey));
    await tester.pump();
    expect(find.text('SAVE PAIR'), findsOneWidget);
    expect(find.text('SAVING…'), findsNothing);
    slow.gate.complete();
    await tester.pump();
    await _waitFor(
      tester,
      () => find.text('Open editor').evaluate().isNotEmpty,
    );
  });

  testWidgets('save failure shows an error toast', (tester) async {
    final pair = _pair();
    await tester.runAsync(() => pairs.save(pair));
    final failing = _FailingSavePairs(database);
    await pumpEdit(tester, pair: pair, service: failing);
    await tester.ensureVisible(find.byKey(folderSyncSavePairKey));
    await tester.tap(find.byKey(folderSyncSavePairKey));
    await tester.pump();
    expect(
      find.text('The sync pair could not be saved. Try again.'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 7));
  });
}
