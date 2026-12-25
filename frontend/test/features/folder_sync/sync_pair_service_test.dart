import 'dart:io';

import 'package:drift/drift.dart' as drift;
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ignore/exclude_rules.dart';
import 'package:syncter/src/features/folder_sync/data/sync_pair_service.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_conflict.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_endpoint.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_enums.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_pair.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_run.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final createdAt = DateTime(2026, 1, 2, 3, 4, 5, 678);

  late Directory tempDir;
  late PathProviderPlatform previousPathProvider;
  late AppDatabase database;
  late SyncPairService service;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('syncter-folder-sync');
    previousPathProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _TestPathProvider(tempDir.path);
  });

  tearDownAll(() async {
    PathProviderPlatform.instance = previousPathProvider;
    await tempDir.delete(recursive: true);
  });

  setUp(() async {
    database = AppDatabase();
    await database.customSelect('SELECT 1').get();
    await database.delete(database.syncConflicts).go();
    await database.delete(database.syncRuns).go();
    await database.delete(database.syncPairs).go();
    await database.delete(database.syncPairTombstones).go();
    service = SyncPairService(database);
  });

  tearDown(() async {
    await database.close();
  });

  test('the times of a pair keep their zone for other devices', () {
    final instant = DateTime.fromMillisecondsSinceEpoch(1798096800000);
    final json = _pair()
        .copyWith(createdAt: instant, updatedAt: instant)
        .toJson();
    for (final field in ['createdAt', 'updatedAt']) {
      expect(json[field], endsWith('Z'));
    }
    expect(SyncPair.fromJson(json).updatedAt.isAtSameMomentAs(instant), isTrue);
  });

  test('save/get round-trips endpoints, filters and every field', () async {
    final pair = _pair(
      id: 'pair-1',
      sources: const [
        SyncEndpoint(
          kind: 'local',
          path: '/Users/me/Documents',
          localPath: '/Users/me/Documents',
        ),
        SyncEndpoint(
          kind: 'remote',
          connectionId: 'connection-1',
          remoteName: 'gdrive',
          path: 'backups/docs',
        ),
      ],
      destinations: const [
        SyncEndpoint(
          kind: 'remote',
          connectionId: 'connection-2',
          remoteName: 's3',
          path: 'bucket/docs',
        ),
      ],
      filters: const ['*.tmp', 'node_modules/'],
    );

    await service.save(pair);
    final loaded = await service.get('pair-1');

    expect(loaded, isNotNull);
    expect(loaded, equals(pair));
    expect(loaded!.sources, hasLength(2));
    expect(loaded.sources.first.kind, 'local');
    expect(loaded.sources.last.remoteName, 'gdrive');
    expect(loaded.filters, ['*.tmp', 'node_modules/']);
    expect(loaded.mode, SyncMode.twoWay);
    expect(loaded.maxDeletePercent, 12.5);
  });

  test('save preserves the existing createdAt', () async {
    final pair = _pair();
    await service.save(pair);

    final later = createdAt.add(const Duration(days: 1));
    await service.save(pair.copyWith(name: 'Renamed', createdAt: later));

    final loaded = await service.get(pair.id);
    expect(loaded!.name, 'Renamed');
    expect(loaded.createdAt, createdAt);
  });

  test('a pinned folder\'s hidden pair stays out of the pair lists', () async {
    await service.save(_pair().copyWith(enabled: true));
    await service.save(
      _pair(id: 'pin-p1', repositoryId: '').copyWith(enabled: true),
    );

    expect((await service.all()).map((pair) => pair.id), ['pair-1']);
    expect((await service.enabledPairs()).map((pair) => pair.id), ['pair-1']);
    expect(await service.get('pin-p1'), isNotNull);
  });

  test('watchForRepository filters by repository and emits saves', () async {
    final watched = service.watchForRepository('repo-1');
    final expectation = expectLater(
      watched,
      emitsThrough(
        predicate<List<SyncPair>>(
          (pairs) => pairs.length == 1 && pairs.single.id == 'pair-1',
        ),
      ),
    );

    await service.save(_pair(id: 'pair-1'));
    await service.save(_pair(id: 'pair-2', repositoryId: 'repo-2'));

    await expectation;
  });

  test('delete cascades runs and conflicts for that pair only', () async {
    await service.save(_pair(id: 'pair-1'));
    await service.save(_pair(id: 'pair-2', repositoryId: 'repo-2'));
    await service.saveRun(_run(id: 'run-1', pairId: 'pair-1'));
    await service.saveRun(_run(id: 'run-2', pairId: 'pair-2'));
    await service.saveConflict(_conflict(id: 'conflict-1', pairId: 'pair-1'));
    await service.saveConflict(_conflict(id: 'conflict-2', pairId: 'pair-2'));

    await service.delete('pair-1');

    expect(await service.get('pair-1'), isNull);
    expect(await service.runs('pair-1'), isEmpty);
    expect(await service.conflicts('pair-1'), isEmpty);
    expect(await service.get('pair-2'), isNotNull);
    expect(await service.runs('pair-2'), hasLength(1));
    expect(await service.conflicts('pair-2'), hasLength(1));
  });

  test('runs and conflicts persist with ordering and resolution', () async {
    await service.save(_pair());
    final first = _run(
      id: 'run-1',
      startedAt: createdAt,
      status: SyncRunStatus.success,
    );
    final second = _run(
      id: 'run-2',
      startedAt: createdAt.add(const Duration(minutes: 10)),
      mode: SyncMode.mirror,
    );
    await service.saveRun(first);
    await service.saveRun(second);

    expect((await service.latestRun('pair-1'))!.id, 'run-2');
    expect((await service.runs('pair-1', limit: 1)).single.id, 'run-2');
    expect((await service.runs('pair-1')).map((run) => run.id), [
      'run-2',
      'run-1',
    ]);

    final heartbeat = createdAt.add(const Duration(minutes: 1));
    await service.updateRunStatus(
      'run-1',
      SyncRunStatus.running,
      heartbeatAt: heartbeat,
    );
    final updated = (await service.runs('pair-1'))
        .firstWhere((run) => run.id == 'run-1');
    expect(updated.status, SyncRunStatus.running);
    expect(updated.heartbeatAt, heartbeat);
    expect(updated.errorMessage, isNull);

    await service.saveConflict(_conflict());
    expect((await service.conflicts('pair-1')).single.path, 'docs/report.pdf');

    await service.resolveConflict('conflict-1', 'local');
    final resolved = (await service.conflicts('pair-1')).single;
    expect(resolved.resolution, 'local');
    expect(resolved.resolvedAt, isNotNull);
  });

  test('malformed JSON and enums fall back to empty/defaults', () async {
    await database
        .into(database.syncPairs)
        .insert(
          SyncPairsCompanion.insert(
            id: 'bad-pair',
            repositoryId: 'repo-1',
            name: 'Bad row',
            sourcesJson: const drift.Value('{not-json'),
            destinationsJson: const drift.Value('[42, "nope"]'),
            filtersJson: const drift.Value('{"not":"a-list"}'),
            mode: const drift.Value('nonsense'),
            status: const drift.Value('nonsense'),
            createdAt: createdAt.millisecondsSinceEpoch,
            updatedAt: createdAt.millisecondsSinceEpoch,
          ),
        );
    await database
        .into(database.syncRuns)
        .insert(
          SyncRunsCompanion.insert(
            id: 'bad-run',
            pairId: 'bad-pair',
            startedAt: createdAt.millisecondsSinceEpoch,
            statsJson: const drift.Value('not-json'),
          ),
        );
    await database
        .into(database.syncConflicts)
        .insert(
          SyncConflictsCompanion.insert(
            id: 'bad-conflict',
            pairId: 'bad-pair',
            runId: 'bad-run',
            path: 'file.txt',
            localMetaJson: const drift.Value('not-json'),
          ),
        );

    final pair = await service.get('bad-pair');
    expect(pair, isNotNull);
    expect(pair!.sources, isEmpty);
    expect(pair.destinations, isEmpty);
    expect(pair.filters, isEmpty);
    expect(pair.mode, SyncMode.copy);
    expect(pair.status, SyncPairStatus.idle);

    final run = await service.latestRun('bad-pair');
    expect(run!.statsJson, '{}');

    final conflict = (await service.conflicts('bad-pair')).single;
    expect(conflict.localMetaJson, '{}');
  });

  test('delete records a tombstone and a newer save clears it', () async {
    final pair = _pair(id: 'pair-tombstone');
    await service.save(pair);
    await service.delete(pair.id);

    final tombstones = await service.tombstones();
    expect(tombstones.map((tombstone) => tombstone.id), contains(pair.id));

    await service.save(
      pair.copyWith(updatedAt: DateTime.now().add(const Duration(minutes: 1))),
    );
    final after = await service.tombstones();
    expect(after.map((tombstone) => tombstone.id), isNot(contains(pair.id)));
  });

  test('pruneTombstones removes only old deletions', () async {
    final pair = _pair(id: 'pair-old-tombstone');
    await service.save(pair);
    await service.delete(pair.id);

    final old = DateTime.now()
        .subtract(const Duration(days: 120))
        .millisecondsSinceEpoch;
    await (database.update(database.syncPairTombstones)
          ..where((table) => table.id.equals(pair.id)))
        .write(SyncPairTombstonesCompanion(deletedAt: drift.Value(old)));

    final removed = await service.pruneTombstones();
    expect(removed, 1);
    expect(await service.tombstones(), isEmpty);
  });

  test('exclude rules round-trip through exclude_json', () async {
    const rules = ExcludeRules(
      entries: [
        ExcludeEntry.path('/Users/me/Documents/raw'),
        ExcludeEntry.pattern('build/**'),
      ],
      followGitignore: false,
    );
    final pair = _pair(id: 'pair-rules').copyWith(excludeRules: rules);
    await service.save(pair);

    final row = await database.select(database.syncPairs).getSingle();
    expect(row.excludeJson, rules.toJsonString());
    final loaded = await service.get('pair-rules');
    expect(loaded!.excludeRules, rules);

    // The cloud copy carries the same object.
    final json = loaded.toJson();
    expect(json['excludeRules'], rules.toJson());
    expect(SyncPair.fromJson(json).excludeRules, rules);
  });
}

SyncPair _pair({
  String id = 'pair-1',
  String repositoryId = 'repo-1',
  List<SyncEndpoint> sources = const [
    SyncEndpoint(kind: 'local', path: '/Users/me/Documents'),
  ],
  List<SyncEndpoint> destinations = const [
    SyncEndpoint(kind: 'remote', connectionId: 'connection-2', path: 'docs'),
  ],
  List<String> filters = const [],
}) {
  final createdAt = DateTime(2026, 1, 2, 3, 4, 5, 678);
  return SyncPair(
    id: id,
    repositoryId: repositoryId,
    name: 'Documents',
    sources: sources,
    destinations: destinations,
    mode: SyncMode.twoWay,
    enabled: false,
    includeSourceFolder: false,
    filters: filters,
    scheduleType: 'interval',
    intervalMinutes: 45,
    debounceSeconds: 9,
    conflictPolicy: 'newer',
    conflictSuffix: '.conflict',
    maxDeleteCount: 42,
    maxDeletePercent: 12.5,
    trashEnabled: false,
    trashPath: '.trash',
    trashRetentionDays: 7,
    encryptionMode: 'preferred',
    networkConstraint: 'wifi',
    batteryAware: false,
    chargingOnly: true,
    status: SyncPairStatus.paused,
    needsResync: true,
    lastRunId: 'run-old',
    createdAt: createdAt,
    updatedAt: createdAt.add(const Duration(minutes: 1)),
  );
}

SyncRun _run({
  String id = 'run-1',
  String pairId = 'pair-1',
  DateTime? startedAt,
  SyncRunStatus status = SyncRunStatus.queued,
  SyncMode mode = SyncMode.copy,
}) {
  return SyncRun(
    id: id,
    pairId: pairId,
    triggerType: 'manual',
    mode: mode,
    status: status,
    startedAt: startedAt ?? DateTime(2026, 1, 2, 3, 4, 5, 678),
    statsJson: '{"copied":3}',
  );
}

SyncConflict _conflict({String id = 'conflict-1', String pairId = 'pair-1'}) {
  return SyncConflict(
    id: id,
    pairId: pairId,
    runId: 'run-1',
    path: 'docs/report.pdf',
    localMetaJson: '{"size":1}',
  );
}

class _TestPathProvider extends PathProviderPlatform {
  _TestPathProvider(this.root);

  final String root;

  @override
  Future<String?> getApplicationSupportPath() async => root;

  @override
  Future<String?> getTemporaryPath() async => root;

  @override
  Future<String?> getApplicationDocumentsPath() async => root;
}
