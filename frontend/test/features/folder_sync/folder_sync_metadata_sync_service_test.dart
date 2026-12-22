import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart' hide Connection;
import 'package:syncter/src/features/account/data/engine_account.dart';
import 'package:syncter/src/features/connections/data/connection_service.dart';
import 'package:syncter/src/features/connections/domain/connection.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/folder_sync/data/folder_sync_metadata_sync_service.dart';
import 'package:syncter/src/features/folder_sync/data/sync_pair_service.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_endpoint.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_enums.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_pair.dart';

/// The account document all devices share.
class _Account implements EngineAccount {
  Map<String, dynamic>? document;

  @override
  Future<Map<String, dynamic>?> documentGet(String key) async =>
      document == null
      ? null
      : Map<String, dynamic>.from(jsonDecode(jsonEncode(document)) as Map);

  @override
  Future<void> documentSet(String key, Map<String, dynamic> value) async =>
      document = value;

  List<Map<String, dynamic>> list(String key) =>
      (document![key] as List).cast<Map<String, dynamic>>();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Connections implements ConnectionService {
  _Connections(this.connections);

  final List<Connection> connections;

  @override
  Future<List<Connection>> getAllConnections() async => connections;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Repositories implements RepositoryConfigService {
  _Repositories(this.repositories);

  final List<RepositoryConfig> repositories;

  @override
  Future<List<RepositoryConfig>> getRepositories() async => repositories;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Device {
  _Device(
    _Account account,
    String? name, {
    this.connectionId = 'cloud',
    String repositoryName = 'Work files',
    String repositoryPath = 'backups/work',
    bool connected = true,
  }) : database = AppDatabase.test(NativeDatabase.memory()) {
    addTearDown(database.close);
    pairs = SyncPairService(database);
    service = FolderSyncMetadataSyncService(
      account,
      pairs,
      _Connections([
        if (connected)
          Connection(
            id: connectionId,
            provider: 's3',
            displayName: 'Cloudflare R2',
            rcloneConfig: '{}',
            createdAt: DateTime(2026),
            updatedAt: DateTime(2026),
          ),
      ]),
      _Repositories([
        if (connected)
          RepositoryConfig(
            id: 'repo-$connectionId',
            name: repositoryName,
            path: repositoryPath,
            type: 's3',
            remoteName: connectionId,
          ),
      ]),
      deviceName: () async => name,
    );
  }

  final String connectionId;
  final AppDatabase database;
  late final SyncPairService pairs;
  late final FolderSyncMetadataSyncService service;

  Future<void> sync() => service.sync();

  Future<SyncPair?> get pair => pairs.get('pair-1');

  Future<void> edit(SyncPair Function(SyncPair pair) change) async {
    final current = (await pair)!;
    await pairs.save(
      change(
        current,
      ).copyWith(updatedAt: current.updatedAt.add(const Duration(minutes: 1))),
    );
    await sync();
  }

  SyncPair own(String folder, {SyncMode mode = SyncMode.mirror}) => SyncPair(
    id: 'pair-1',
    repositoryId: 'repo-$connectionId',
    name: 'Documents',
    sources: [SyncEndpoint(path: folder, localPath: folder)],
    destinations: [
      SyncEndpoint(
        kind: 'remote',
        connectionId: connectionId,
        remoteName: connectionId,
        path: 'mirrors/documents',
      ),
    ],
    mode: mode,
    status: SyncPairStatus.syncing,
    needsResync: true,
    lastRunId: 'run-of-$folder',
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
  );
}

void main() {
  late _Account account;
  late _Device mac;
  late _Device laptop;

  setUp(() async {
    account = _Account();
    mac = _Device(account, 'Mac mini');
    laptop = _Device(account, 'Laptop', connectionId: 'cloud-2');
    await mac.pairs.save(mac.own('/Users/me/Documents'));
    await mac.sync();
    await laptop.sync();
  });

  /// "Turn on for this device" on the pair page.
  Future<void> turnOn(_Device device, String folder) async {
    final pair = (await device.pair)!;
    await device.pairs.save(
      pair.copyWith(
        enabled: true,
        sources: [SyncEndpoint(path: folder, localPath: folder)],
      ),
    );
    await device.sync();
  }

  test('a pair arrives switched off, without folder or run state', () async {
    final pair = (await laptop.pair)!;
    expect(pair.enabled, isFalse);
    expect(pair.setUpOn, 'Mac mini');
    expect(pair.sources.single.path, isEmpty);
    expect(pair.sources.single.localPath, isNull);
    expect(pair.sources.single.setUpPath, '/Users/me/Documents');
    expect(pair.destinations.single.connectionId, 'cloud-2');
    expect(pair.repositoryId, 'repo-cloud-2');
    expect(pair.status, SyncPairStatus.idle);
    expect(pair.needsResync, isFalse);
    expect(pair.lastRunId, isNull);
    expect(await laptop.pairs.enabledPairs(), isEmpty);

    final shared = account.list('pairs').single;
    expect(shared.keys, isNot(contains('status')));
    expect(shared.keys, isNot(contains('lastRunId')));
    expect(shared.keys, isNot(contains('needsResync')));
    expect(shared['setUpOn'], 'Mac mini');
  });

  test('turning it on changes nothing on the other device', () async {
    await turnOn(laptop, '/home/me/docs');
    await mac.sync();
    expect((await laptop.pair)!.setUpOn, isNull);
    expect((await laptop.pair)!.sources.single.path, '/home/me/docs');
    expect((await mac.pair)!.sources.single.path, '/Users/me/Documents');
    expect(account.list('pairs').single['setUpOn'], 'Mac mini');
  });

  test('settings travel both ways; on/off, folder and state do not', () async {
    await turnOn(laptop, '/home/me/docs');
    await laptop.edit(
      (pair) => pair.copyWith(intervalMinutes: 77, enabled: false),
    );
    await mac.sync();
    final onMac = (await mac.pair)!;
    expect(onMac.intervalMinutes, 77);
    expect(onMac.enabled, isTrue);
    expect(onMac.sources.single.path, '/Users/me/Documents');
    expect(onMac.lastRunId, 'run-of-/Users/me/Documents');
    expect(onMac.destinations.single.connectionId, 'cloud');

    await mac.edit((pair) => pair.copyWith(name: 'Papers'));
    await laptop.sync();
    final onLaptop = (await laptop.pair)!;
    expect(onLaptop.name, 'Papers');
    expect(onLaptop.enabled, isFalse);
    expect(onLaptop.sources.single.path, '/home/me/docs');
  });

  test('a device that has not turned it on stays off after an edit', () async {
    await mac.edit((pair) => pair.copyWith(name: 'Papers'));
    await laptop.sync();
    final pair = (await laptop.pair)!;
    expect(pair.name, 'Papers');
    expect(pair.enabled, isFalse);
    expect(pair.setUpOn, 'Mac mini');
  });

  test('a pair changed to two-way asks again which side wins', () async {
    await turnOn(laptop, '/home/me/docs');
    await mac.edit((pair) => pair.copyWith(mode: SyncMode.twoWay));
    await laptop.sync();
    expect((await laptop.pair)!.needsResync, isTrue);
  });

  test('a pair without a local folder also waits for this device', () async {
    await mac.edit(
      (pair) => pair.copyWith(
        sources: const [
          SyncEndpoint(
            kind: 'remote',
            connectionId: 'cloud',
            remoteName: 'cloud',
            path: 'in',
          ),
        ],
      ),
    );
    final phone = _Device(account, null, connectionId: 'cloud-3');
    await phone.sync();
    final pair = (await phone.pair)!;
    expect(pair.enabled, isFalse);
    expect(pair.setUpOn, 'Mac mini');
    expect(pair.sources.single.path, 'in');
  });

  test('a device that cannot match a pair passes on all it needs', () async {
    await mac.edit((pair) => pair.copyWith(name: 'Papers'));
    final other = _Device(account, 'Work', connected: false);
    await other.sync();
    expect(await other.pair, isNull);
    expect(account.list('pairs').single['name'], 'Papers');
    expect(account.list('repositories').single['path'], 'backups/work');
    expect(account.list('connections').single['id'], 'cloud');

    final late = _Device(account, 'New Mac', connectionId: 'cloud-9');
    await late.sync();
    expect((await late.pair)!.name, 'Papers');
  });

  test(
    'a pair deleted long ago stays deleted for a device that was away',
    () async {
      await turnOn(laptop, '/home/me/docs');
      await mac.sync();
      await mac.pairs.delete('pair-1', deletedAt: DateTime(2026, 1, 2));
      await mac.sync();
      await mac.sync();

      await laptop.sync();
      expect(await laptop.pair, isNull);
      await mac.sync();
      expect(await mac.pair, isNull);
      expect(account.list('pairs'), isEmpty);
    },
  );

  test('a backup that only shares the name is not the same backup', () async {
    final other = _Device(
      account,
      'Work',
      connectionId: 'cloud-8',
      repositoryPath: 'backups/other',
    );
    await other.sync();
    expect(await other.pair, isNull);
  });
}
