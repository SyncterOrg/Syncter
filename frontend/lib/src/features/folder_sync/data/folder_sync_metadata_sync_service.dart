import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/ffi/repository.dart' show FfiException;
import '../../account/data/engine_account.dart';
import '../../connections/data/connection_service.dart';
import '../../connections/domain/connection.dart';
import '../../dashboard/data/current_device_name.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/domain/repository_config.dart';
import '../domain/sync_endpoint.dart';
import '../domain/sync_enums.dart';
import '../domain/sync_pair.dart';
import 'sync_pair_service.dart';

part 'folder_sync_metadata_sync_service.g.dart';

const folderSyncMetadataKind = 'folder_sync_pairs';

class FolderSyncMetadataSyncResult {
  const FolderSyncMetadataSyncResult({
    this.imported = 0,
    this.skipped = 0,
    this.pushed = false,
    this.cloudUnavailable = false,
  });

  final int imported;
  final int skipped;
  final bool pushed;
  final bool cloudUnavailable;
}

/// Syncs pair definitions and endpoint mappings, never file bytes or
/// credentials. Endpoints are remapped to local repository/connection IDs.
///
/// Whether a pair is on, its local folder and its run state belong to each
/// device. A pair from another device arrives switched off and without a
/// local folder, so it cannot run before the person turns it on here.
class FolderSyncMetadataSyncService {
  FolderSyncMetadataSyncService(
    this._account,
    this._pairs,
    this._connections,
    this._repositories, {
    Future<String?> Function() deviceName = currentDeviceName,
  }) : _deviceName = deviceName;

  final EngineAccount _account;
  final SyncPairService _pairs;
  final ConnectionService _connections;
  final RepositoryConfigService _repositories;
  final Future<String?> Function() _deviceName;

  Future<FolderSyncMetadataSyncResult> sync() async {
    Map<String, dynamic>? payload;
    try {
      payload = await _account.documentGet(folderSyncMetadataKind);
    } on Object catch (error) {
      debugPrint('[FolderSyncMetadata] not read: ${_reason(error)}');
      return const FolderSyncMetadataSyncResult(cloudUnavailable: true);
    }

    final localRepositories = await _repositories.getRepositories();
    final localConnections = await _connections.getAllConnections();
    final remoteRepositories = _mapList(payload?['repositories']);
    final remoteConnections = _mapList(payload?['connections']);
    var imported = 0;
    var skipped = 0;

    for (final raw in _list(payload?['deleted_pairs'])) {
      if (raw is! Map) continue;
      final id = (raw['id'] ?? '').toString();
      final deletedAt = _millis(raw['deletedAt']);
      if (id.isEmpty || deletedAt == null) continue;
      final local = await _pairs.get(id);
      if (local == null) {
        await _pairs.delete(id, deletedAt: deletedAt);
      } else if (!local.updatedAt.isAfter(deletedAt)) {
        await _pairs.delete(id, deletedAt: deletedAt);
      }
    }
    final localTombstones = {
      for (final tombstone in await _pairs.tombstones())
        tombstone.id: tombstone.deletedAt,
    };

    // Every pair as it came, to pass it on unless this device changed it.
    final received = <String, ({SyncPair pair, Map<String, dynamic> raw})>{};
    for (final rawPair in _list(payload?['pairs'])) {
      if (rawPair is! Map) continue;
      final rawPairMap = Map<String, dynamic>.from(rawPair);
      final pair = SyncPair.fromJson(rawPairMap);
      final deletedAt = localTombstones[pair.id];
      if (deletedAt != null && !pair.updatedAt.isAfter(deletedAt)) {
        skipped++;
        continue;
      }
      received[pair.id] = (pair: pair, raw: rawPairMap);
      final repository = _matchRepository(
        localRepositories,
        localConnections,
        remoteRepositories,
        remoteConnections,
        pair.repositoryId,
      );
      if (repository == null) {
        skipped++;
        continue;
      }

      final local = await _pairs.get(pair.id);
      final setUpOn = (rawPairMap['setUpOn'] ?? '').toString();
      List<SyncEndpoint>? remap(
        List<SyncEndpoint> endpoints,
        List<SyncEndpoint> own,
      ) {
        final result = <SyncEndpoint>[];
        for (final (index, endpoint) in endpoints.indexed) {
          if (endpoint.kind != 'remote') {
            final mine = own.elementAtOrNull(index);
            result.add(
              mine != null && mine.kind == 'local' && mine.setUpOn == null
                  ? mine
                  : SyncEndpoint(
                      setUpOn: setUpOn,
                      setUpPath: endpoint.localPath ?? endpoint.path,
                    ),
            );
            continue;
          }
          final mapped = _matchConnection(
            localConnections,
            remoteConnections,
            endpoint.connectionId ?? endpoint.remoteName,
          );
          if (mapped == null) return null;
          result.add(
            endpoint.copyWith(connectionId: mapped.id, remoteName: mapped.id),
          );
        }
        return result;
      }

      var sources = remap(pair.sources, local?.sources ?? const []);
      final destinations = remap(
        pair.destinations,
        local?.destinations ?? const [],
      );
      if (sources == null || destinations == null) {
        skipped++;
        continue;
      }
      if (local != null && !pair.updatedAt.isAfter(local.updatedAt)) {
        skipped++;
        continue;
      }
      final known = local != null && local.setUpOn == null;
      if (!known &&
          sources.isNotEmpty &&
          [
            ...sources,
            ...destinations,
          ].every((endpoint) => endpoint.setUpOn == null)) {
        // Without a local folder the first side carries the name.
        final first = sources.first;
        sources = [
          SyncEndpoint(
            kind: first.kind,
            connectionId: first.connectionId,
            remoteName: first.remoteName,
            path: first.path,
            setUpOn: setUpOn,
          ),
          ...sources.skip(1),
        ];
      }
      final merged = pair.copyWith(
        repositoryId: repository.id,
        sources: sources,
        destinations: destinations,
        status: local?.status ?? SyncPairStatus.idle,
        needsResync: local?.needsResync ?? false,
        lastRunId: local?.lastRunId,
      );
      await _pairs.save(
        merged.copyWith(
          enabled: known && local.enabled && merged.setUpOn == null,
          needsResync:
              merged.needsResync || (known && merged.startsOver(local)),
        ),
      );
      imported++;
    }

    final device = await _thisDevice();
    final allPairs = await _pairs.all();
    final outgoingPairs = <String, Map<String, dynamic>>{
      for (final entry in received.entries) entry.key: entry.value.raw,
      for (final pair in allPairs)
        if (!(localTombstones[pair.id]?.isAfter(pair.updatedAt) ?? false))
          if (received[pair.id]?.pair.updatedAt case final updatedAt
              when updatedAt == null || pair.updatedAt.isAfter(updatedAt))
            pair.id: _toShared(pair, device),
    };
    for (final pair in outgoingPairs.values) {
      _ownState.forEach(pair.remove);
    }
    final repositoryIds = {
      for (final pair in outgoingPairs.values) '${pair['repositoryId']}',
    };
    final connectionIds = {
      for (final pair in outgoingPairs.values)
        for (final side in ['sources', 'destinations'])
          for (final endpoint in _mapList(pair[side])) ...[
            '${endpoint['connectionId']}',
            '${endpoint['remoteName']}',
          ],
      for (final repository in remoteRepositories)
        if (repositoryIds.contains('${repository['id']}'))
          '${repository['remoteName']}',
    };
    final envelope = <String, dynamic>{
      'schema': 1,
      'repositories': [
        for (final repository in localRepositories)
          {
            'id': repository.id,
            'name': repository.name,
            'remoteName': repository.remoteName,
            'path': repository.path,
            'type': repository.type,
          },
        // What a pair passed on needs, so that other devices can match it.
        for (final repository in remoteRepositories)
          if (repositoryIds.contains('${repository['id']}') &&
              localRepositories.every((own) => own.id != repository['id']))
            repository,
      ],
      'connections': [
        for (final connection in localConnections)
          {
            'id': connection.id,
            'provider': connection.provider,
            'displayName': connection.displayName,
          },
        for (final connection in remoteConnections)
          if (connectionIds.contains('${connection['id']}') &&
              localConnections.every((own) => own.id != connection['id']))
            connection,
      ],
      'pairs': outgoingPairs.values.toList(growable: false),
      'deleted_pairs': [
        for (final tombstone in await _pairs.tombstones())
          {
            'id': tombstone.id,
            'deletedAt': tombstone.deletedAt.millisecondsSinceEpoch,
          },
      ],
    };

    try {
      await _account.documentSet(folderSyncMetadataKind, envelope);
    } on Object catch (error) {
      debugPrint('[FolderSyncMetadata] not written: ${_reason(error)}');
      return FolderSyncMetadataSyncResult(
        imported: imported,
        skipped: skipped,
        cloudUnavailable: true,
      );
    }

    await _pairs.pruneTombstones();
    return FolderSyncMetadataSyncResult(
      imported: imported,
      skipped: skipped,
      pushed: true,
    );
  }

  static Object _reason(Object error) =>
      error is FfiException ? '${error.code}' : error.runtimeType;

  /// Whether the pair is on, and how a run left it, on one device; it says
  /// nothing about another.
  static const _ownState = ['enabled', 'status', 'needsResync', 'lastRunId'];

  /// [pair] as other devices get it. They only show its folder.
  static Map<String, dynamic> _toShared(SyncPair pair, String device) {
    List<SyncEndpoint> shown(List<SyncEndpoint> endpoints) => [
      for (final endpoint in endpoints)
        SyncEndpoint(
          kind: endpoint.kind,
          connectionId: endpoint.connectionId,
          remoteName: endpoint.remoteName,
          path: endpoint.setUpPath ?? endpoint.path,
          localPath: endpoint.setUpPath ?? endpoint.localPath,
        ),
    ];
    return {
      ...pair
          .copyWith(
            sources: shown(pair.sources),
            destinations: shown(pair.destinations),
          )
          .toJson(),
      'setUpOn': pair.setUpOn ?? device,
    };
  }

  Future<String> _thisDevice() async {
    try {
      return await _deviceName() ?? '';
    } on Object {
      return '';
    }
  }

  DateTime? _millis(Object? value) {
    if (value is num) {
      return DateTime.fromMillisecondsSinceEpoch(value.toInt());
    }
    final parsed = int.tryParse('$value');
    return parsed == null ? null : DateTime.fromMillisecondsSinceEpoch(parsed);
  }

  List<Object?> _list(Object? value) => value is List ? value : const [];

  List<Map<String, dynamic>> _mapList(Object? value) => [
    for (final entry in _list(value))
      if (entry is Map) Map<String, dynamic>.from(entry),
  ];

  Map<String, dynamic>? _repositoryDescriptor(
    List<Map<String, dynamic>> repositories,
    String id,
  ) {
    for (final repository in repositories) {
      if ((repository['id'] ?? '').toString() == id) return repository;
    }
    return null;
  }

  /// The same backup on this device: by ID, else by its place. A name says
  /// nothing, since two backups can share one.
  RepositoryConfig? _matchRepository(
    List<RepositoryConfig> local,
    List<Connection> localConnections,
    List<Map<String, dynamic>> remoteRepositories,
    List<Map<String, dynamic>> remoteConnections,
    String remoteId,
  ) {
    for (final repository in local) {
      if (repository.id == remoteId) return repository;
    }
    final descriptor = _repositoryDescriptor(remoteRepositories, remoteId);
    if (descriptor == null) return null;
    final remoteName = (descriptor['remoteName'] ?? '').toString();
    final path = (descriptor['path'] ?? '').toString();
    final connection = _matchConnection(
      localConnections,
      remoteConnections,
      remoteName,
    );
    for (final repository in local) {
      if (repository.path == path &&
          (repository.remoteName == remoteName ||
              (connection != null && repository.remoteName == connection.id))) {
        return repository;
      }
    }
    return null;
  }

  Connection? _matchConnection(
    List<Connection> local,
    List<Map<String, dynamic>> remoteConnections,
    String? remoteId,
  ) {
    if (remoteId != null && remoteId.isNotEmpty) {
      for (final connection in local) {
        if (connection.id == remoteId) return connection;
      }
    }
    Map<String, dynamic>? descriptor;
    for (final entry in remoteConnections) {
      if ((entry['id'] ?? '').toString() == remoteId) {
        descriptor = entry;
        break;
      }
    }
    if (descriptor == null) return null;
    final provider = (descriptor['provider'] ?? '').toString();
    final displayName = (descriptor['displayName'] ?? '').toString();
    final same = local
        .where(
          (connection) =>
              connection.provider == provider &&
              connection.displayName == displayName,
        )
        .toList(growable: false);
    // Two of one name: a guess could sync into the wrong storage.
    return same.length == 1 ? same.single : null;
  }
}

@Riverpod(keepAlive: true)
FolderSyncMetadataSyncService folderSyncMetadataSyncService(Ref ref) {
  return FolderSyncMetadataSyncService(
    ref.watch(engineAccountProvider),
    ref.watch(syncPairServiceProvider),
    ref.watch(connectionServiceProvider),
    ref.watch(repositoryConfigServiceProvider),
  );
}
