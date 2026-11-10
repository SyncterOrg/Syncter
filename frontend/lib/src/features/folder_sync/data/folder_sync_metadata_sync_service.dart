import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../auth/data/sync_client_service.dart';
import '../../connections/data/connection_service.dart';
import '../../connections/domain/connection.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/domain/repository_config.dart';
import '../domain/sync_endpoint.dart';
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
    this.retry = false,
  });

  final int imported;
  final int skipped;
  final bool pushed;
  final bool cloudUnavailable;
  final bool retry;
}

/// Syncs pair definitions and endpoint mappings, never file bytes or
/// credentials. Endpoints are remapped to local repository/connection IDs.
class FolderSyncMetadataSyncService {
  FolderSyncMetadataSyncService(
    this._syncClient,
    this._pairs,
    this._connections,
    this._repositories,
  );

  final SyncClientService _syncClient;
  final SyncPairService _pairs;
  final ConnectionService _connections;
  final RepositoryConfigService _repositories;

  Future<FolderSyncMetadataSyncResult> sync() async {
    for (var attempt = 0; attempt < 2; attempt++) {
      final result = await _syncOnce();
      if (!result.retry) return result;
    }
    return const FolderSyncMetadataSyncResult(cloudUnavailable: true);
  }

  Future<FolderSyncMetadataSyncResult> _syncOnce() async {
    SyncDocumentSnapshot remote;
    try {
      remote = await _syncClient.getSyncDocument(folderSyncMetadataKind);
    } on Object {
      return const FolderSyncMetadataSyncResult(cloudUnavailable: true);
    }

    final localRepositories = await _repositories.getRepositories();
    final localConnections = await _connections.getAllConnections();
    final payload = remote.payload;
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

    final carriedPairs = <String, Map<String, dynamic>>{};
    for (final rawPair in _list(payload?['pairs'])) {
      if (rawPair is! Map) continue;
      final rawPairMap = Map<String, dynamic>.from(rawPair);
      final pair = SyncPair.fromJson(rawPairMap);
      final deletedAt = localTombstones[pair.id];
      if (deletedAt != null && !pair.updatedAt.isAfter(deletedAt)) {
        skipped++;
        continue;
      }
      final descriptor = _repositoryDescriptor(
        remoteRepositories,
        pair.repositoryId,
      );
      final repository = _matchRepository(
        localRepositories,
        descriptor,
        pair.repositoryId,
      );
      if (repository == null) {
        carriedPairs[pair.id] = rawPairMap;
        skipped++;
        continue;
      }

      List<SyncEndpoint>? remap(List<SyncEndpoint> endpoints) {
        final result = <SyncEndpoint>[];
        for (final endpoint in endpoints) {
          if (endpoint.kind != 'remote') {
            result.add(endpoint);
            continue;
          }
          final mapped = _matchConnection(
            localConnections,
            remoteConnections,
            endpoint,
          );
          if (mapped == null) return null;
          result.add(
            endpoint.copyWith(connectionId: mapped.id, remoteName: mapped.id),
          );
        }
        return result;
      }

      final sources = remap(pair.sources);
      final destinations = remap(pair.destinations);
      if (sources == null || destinations == null) {
        carriedPairs[pair.id] = rawPairMap;
        skipped++;
        continue;
      }
      final local = await _pairs.get(pair.id);
      if (local != null && !pair.updatedAt.isAfter(local.updatedAt)) {
        skipped++;
        continue;
      }
      await _pairs.save(
        pair.copyWith(
          repositoryId: repository.id,
          sources: sources,
          destinations: destinations,
        ),
      );
      imported++;
    }

    final allPairs = await _pairs.all();
    final outgoingPairs = <String, Map<String, dynamic>>{
      for (final entry in carriedPairs.entries) entry.key: entry.value,
      for (final pair in allPairs)
        if (!(localTombstones[pair.id]?.isAfter(pair.updatedAt) ?? false))
          pair.id: pair.toJson(),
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
      ],
      'connections': [
        for (final connection in localConnections)
          {
            'id': connection.id,
            'provider': connection.provider,
            'displayName': connection.displayName,
          },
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
      await _syncClient.putSyncDocument(
        kind: folderSyncMetadataKind,
        payload: envelope,
        baseVersion: remote.exists ? remote.version : null,
      );
    } on SyncDocumentConflictException {
      return FolderSyncMetadataSyncResult(
        imported: imported,
        skipped: skipped,
        cloudUnavailable: true,
        retry: true,
      );
    } on Object {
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

  RepositoryConfig? _matchRepository(
    List<RepositoryConfig> local,
    Map<String, dynamic>? descriptor,
    String remoteId,
  ) {
    for (final repository in local) {
      if (repository.id == remoteId) return repository;
    }
    if (descriptor == null) return null;
    final remoteName = (descriptor['remoteName'] ?? '').toString();
    final path = (descriptor['path'] ?? '').toString();
    for (final repository in local) {
      if (repository.remoteName == remoteName && repository.path == path) {
        return repository;
      }
    }
    final name = (descriptor['name'] ?? '').toString();
    for (final repository in local) {
      if (repository.name == name) return repository;
    }
    return null;
  }

  Connection? _matchConnection(
    List<Connection> local,
    List<Map<String, dynamic>> remoteConnections,
    SyncEndpoint endpoint,
  ) {
    final remoteId = endpoint.connectionId ?? endpoint.remoteName;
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
    for (final connection in local) {
      if (connection.provider == provider &&
          connection.displayName == displayName) {
        return connection;
      }
    }
    return null;
  }
}

@riverpod
FolderSyncMetadataSyncService folderSyncMetadataSyncService(Ref ref) {
  return FolderSyncMetadataSyncService(
    ref.watch(syncClientServiceProvider),
    ref.watch(syncPairServiceProvider),
    ref.watch(connectionServiceProvider),
    ref.watch(repositoryConfigServiceProvider),
  );
}
