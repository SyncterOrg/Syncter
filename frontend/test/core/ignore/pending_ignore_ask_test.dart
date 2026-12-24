import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ignore/exclude_rules.dart';
import 'package:syncter/src/core/ignore/ignore_detection_service.dart';
import 'package:syncter/src/core/ignore/ignore_problem.dart';
import 'package:syncter/src/core/ignore/pending_ignore_ask.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/folder_sync/data/sync_pair_service.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_endpoint.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_pair.dart';
import 'package:syncter/src/features/sync/data/sync_policy_service.dart';
import 'package:syncter/src/features/sync/domain/sync_types.dart';

class _FakeRepositories implements RepositoryConfigService {
  _FakeRepositories(this.repositories);

  final List<RepositoryConfig> repositories;
  final saved = <({String id, ExcludeRules rules})>[];

  @override
  Future<List<RepositoryConfig>> getRepositories() async => repositories;

  @override
  Future<RepositoryConfig?> getRepository(String id) async {
    for (final repo in repositories) {
      if (repo.id == id) return repo;
    }
    return null;
  }

  @override
  Future<void> saveExcludeRules(String repositoryId, ExcludeRules rules) async {
    saved.add((id: repositoryId, rules: rules));
    final index = repositories.indexWhere((repo) => repo.id == repositoryId);
    if (index < 0) return;
    final updated = [...repositories];
    updated[index] = updated[index].copyWith(excludeRules: rules);
    repositories
      ..clear()
      ..addAll(updated);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeDetection implements IgnoreDetectionService {
  IgnoreDetectionResult result = const IgnoreDetectionResult.empty();
  IgnoreDetectionResult? deepResult;
  Completer<IgnoreDetectionResult>? deepGate;
  final paths = <List<String>>[];
  final deepPaths = <List<String>>[];

  @override
  Future<IgnoreDetectionResult> detectPaths(
    List<String> paths, {
    bool recursive = false,
  }) async {
    if (recursive) {
      deepPaths.add(paths);
      final gate = deepGate;
      if (gate != null) return gate.future;
      return deepResult ?? result;
    }
    this.paths.add(paths);
    return result;
  }

  @override
  Future<IgnoreDetectionResult> detectUploadedFiles(List<String> files) async =>
      result;
}

RepositoryConfig _repo({ExcludeRules? rules}) => RepositoryConfig(
  id: 'repo-1',
  name: 'Documents',
  path: '/repo',
  excludeRules: rules ?? const ExcludeRules.empty(),
);

SyncPair _pair({ExcludeRules? rules}) => SyncPair(
  id: 'pair-1',
  repositoryId: 'repo-1',
  name: 'Docs',
  sources: const [SyncEndpoint(kind: 'local', path: '/src', localPath: '/src')],
  destinations: const [
    SyncEndpoint(kind: 'local', path: '/dst', localPath: '/dst'),
  ],
  excludeRules: rules ?? const ExcludeRules.empty(),
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase database;
  late SyncPairService pairs;
  late _FakeRepositories repositories;
  late _FakeDetection detection;
  late ProviderContainer container;

  setUp(() {
    database = AppDatabase.test(NativeDatabase.memory());
    pairs = SyncPairService(database);
    repositories = _FakeRepositories([_repo()]);
    detection = _FakeDetection();
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        repositoryConfigServiceProvider.overrideWithValue(repositories),
        syncPairServiceProvider.overrideWithValue(pairs),
        syncPolicyServiceProvider.overrideWithValue(
          SyncPolicyService(database: database),
        ),
        ignoreDetectionServiceProvider.overrideWithValue(detection),
      ],
    );
    // The controller is keepAlive, so a screen that has not mounted yet
    // cannot lose the queue; the listener here mirrors that screen.
    container.listen(pendingIgnoreAskControllerProvider, (_, _) {});
  });

  tearDown(() async {
    container.dispose();
    await database.close();
  });

  PendingIgnoreAskController controller() =>
      container.read(pendingIgnoreAskControllerProvider.notifier);
  PendingIgnoreAskState askState() =>
      container.read(pendingIgnoreAskControllerProvider);

  test(
    'shows one sheet at a time and never resolves without an answer',
    () async {
      final first = controller().askBackup(
        repository: _repo(),
        type: IgnoreFileType.gitignore,
      );
      final second = controller().askSyncPair(
        pair: _pair(),
        type: IgnoreFileType.stignore,
      );
      await Future<void>.delayed(Duration.zero);

      expect(askState().current?.ownerId, 'repo-1');
      expect(askState().current?.isSyncPair, isFalse);
      expect(askState().current?.type, IgnoreFileType.gitignore);
      expect(askState().queued, 1);

      var firstDone = false;
      var secondDone = false;
      unawaited(first.then((_) => firstDone = true));
      unawaited(second.then((_) => secondDone = true));
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(firstDone, isFalse);
      expect(secondDone, isFalse);
      expect(askState().isAsking, isTrue);
      expect(repositories.saved, isEmpty);

      controller().answer(true);
      expect(await first, isTrue);
      expect(firstDone, isTrue);
      expect(repositories.saved.single.id, 'repo-1');
      expect(repositories.saved.single.rules.followGitignore, isTrue);

      await Future<void>.delayed(Duration.zero);
      expect(askState().current?.ownerId, 'pair-1');
      expect(askState().current?.isSyncPair, isTrue);
      expect(askState().current?.type, IgnoreFileType.stignore);
      expect(askState().queued, 0);

      controller().answer(false);
      expect(await second, isFalse);
      expect(repositories.saved, hasLength(1));
      expect(askState().isAsking, isFalse);
    },
  );

  test('answer without a pending ask changes nothing', () {
    controller().answer(true);
    expect(askState().isAsking, isFalse);
  });

  test('asks on next open for unanswered files a scheduled run met', () async {
    await SyncPolicyService(
      database: database,
    ).savePolicy('repo-1', const SyncPolicy(syncSources: ['/data/Documents']));
    final backup = _repo(
      rules: const ExcludeRules(entries: [ExcludeEntry.pattern('*.tmp')]),
    );
    repositories.repositories[0] = backup;
    final pair = _pair();
    detection.result = const IgnoreDetectionResult(
      hasGitignore: true,
      hasStignore: false,
    );

    final open = controller().askPendingOnOpen(
      repositories: [backup],
      pairs: [pair],
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(askState().current?.ownerId, 'repo-1');
    expect(askState().current?.type, IgnoreFileType.gitignore);

    controller().answer(true);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(askState().current?.ownerId, 'pair-1');
    expect(askState().current?.type, IgnoreFileType.gitignore);

    controller().answer(false);
    await open;

    expect(repositories.saved.single.rules.followGitignore, isTrue);
    expect(
      repositories.saved.single.rules.entries,
      backup.excludeRules.entries,
    );
    final savedPair = await pairs.get('pair-1');
    expect(savedPair!.excludeRules.followGitignore, isFalse);
  });

  test('asks for a local pair source stored only in path', () async {
    detection.result = const IgnoreDetectionResult(hasGitignore: true);
    final pair = SyncPair(
      id: 'pair-path-only',
      repositoryId: 'repo-1',
      name: 'Docs',
      sources: const [SyncEndpoint(kind: 'local', path: '/src/only-path')],
      destinations: const [
        SyncEndpoint(kind: 'local', path: '/dst', localPath: '/dst'),
      ],
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );
    await pairs.save(pair);

    final open = controller().askPendingOnOpen(
      repositories: const [],
      pairs: [pair],
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(detection.paths, [
      ['/src/only-path'],
    ]);
    expect(askState().current?.ownerId, 'pair-path-only');

    controller().answer(true);
    await open;
    expect(
      (await pairs.get('pair-path-only'))!.excludeRules.followGitignore,
      isTrue,
    );
  });

  test('asks top-level first and queues deeper findings later', () async {
    await SyncPolicyService(
      database: database,
    ).savePolicy('repo-1', const SyncPolicy(syncSources: ['/data/Documents']));
    final backup = _repo();
    repositories.repositories[0] = backup;
    detection.result = const IgnoreDetectionResult(hasStignore: true);
    detection.deepResult = const IgnoreDetectionResult(
      hasGitignore: true,
      hasStignore: true,
    );
    final gate = Completer<IgnoreDetectionResult>();
    detection.deepGate = gate;
    final open = controller().askPendingOnOpen(
      repositories: [backup],
      pairs: const [],
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(askState().current?.type, IgnoreFileType.stignore);
    expect(detection.deepPaths, hasLength(1));
    controller().answer(false);
    await open;
    gate.complete(detection.deepResult!);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(askState().current?.type, IgnoreFileType.gitignore);
    controller().answer(true);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(
      repositories.repositories.single.excludeRules.followGitignore,
      isTrue,
    );
    expect(
      repositories.repositories.single.excludeRules.followStignore,
      isFalse,
    );
  });

  test('asks only for the file type that is still unanswered', () async {
    await SyncPolicyService(
      database: database,
    ).savePolicy('repo-1', const SyncPolicy(syncSources: ['/data/Documents']));
    detection.result = const IgnoreDetectionResult(
      hasGitignore: true,
      hasStignore: true,
    );
    final backup = _repo(rules: const ExcludeRules(followGitignore: true));
    repositories.repositories[0] = backup;

    final open = controller().askPendingOnOpen(
      repositories: [backup],
      pairs: const [],
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(askState().current?.type, IgnoreFileType.stignore);

    controller().answer(false);
    await open;
    expect(
      repositories.repositories.single.excludeRules.followStignore,
      isFalse,
    );
  });

  test(
    'answered questions read no folder, open ones as few as needed',
    () async {
      const sources = SyncPolicy(syncSources: ['/data/Photos', '/data/Code']);
      await SyncPolicyService(database: database).savePolicy('repo-1', sources);
      Future<void> openApp() async {
        detection.paths.clear();
        detection.deepPaths.clear();
        await controller().askPendingOnOpen(
          repositories: repositories.repositories,
          pairs: await pairs.all(),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }

      // No answer for .gitignore and none found: searched once, not each time.
      repositories.repositories[0] = _repo(
        rules: const ExcludeRules(followStignore: true),
      );
      await openApp();
      expect(detection.deepPaths, [
        ['/data/Photos'],
        ['/data/Code'],
      ]);
      await openApp();
      expect(detection.paths, hasLength(1));
      expect(detection.deepPaths, isEmpty);

      // A week later it looks again, and stops at the first find.
      await database.customStatement(
        "UPDATE app_preferences SET value = '{}' "
        "WHERE key = 'ignore_files_searched_v1'",
      );
      detection.deepResult = const IgnoreDetectionResult(hasGitignore: true);
      await openApp();
      expect(detection.deepPaths, [
        ['/data/Photos'],
      ]);
      controller().answer(true);
      await Future<void>.delayed(const Duration(milliseconds: 10));

      // Every question answered: nothing is read.
      await pairs.save(
        _pair(
          rules: const ExcludeRules(
            followGitignore: true,
            followStignore: true,
          ),
        ),
      );
      await openApp();
      expect(detection.paths, isEmpty);
      expect(detection.deepPaths, isEmpty);
    },
  );

  test('does not ask for a saved answer, true or false', () async {
    await SyncPolicyService(
      database: database,
    ).savePolicy('repo-1', const SyncPolicy(syncSources: ['/data/Documents']));
    detection.result = const IgnoreDetectionResult(
      hasGitignore: true,
      hasStignore: true,
    );
    await controller().askPendingOnOpen(
      repositories: [
        _repo(
          rules: const ExcludeRules(
            followGitignore: true,
            followStignore: false,
          ),
        ),
      ],
      pairs: const [],
    );
    expect(askState().isAsking, isFalse);
    expect(repositories.saved, isEmpty);
  });
}
