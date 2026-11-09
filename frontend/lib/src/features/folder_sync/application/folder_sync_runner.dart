import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';
import '../../../core/ffi/bridge.dart';
import '../../connections/data/connection_service.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../data/sync_pair_service.dart';
import '../domain/sync_endpoint.dart';
import '../domain/sync_enums.dart';
import '../domain/sync_pair.dart';
import '../domain/sync_run.dart';

part 'folder_sync_runner.g.dart';

/// Raised when a sync pair cannot be started. [code] is stable for UI mapping.
class FolderSyncException implements Exception {
  const FolderSyncException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => message;
}

abstract class FolderSyncBackend {
  Map<String, dynamic> start(Map<String, dynamic> request);
  Map<String, dynamic> poll(String runId);
  Map<String, dynamic> cancel(String runId);
}

class FfiFolderSyncBackend implements FolderSyncBackend {
  const FfiFolderSyncBackend();

  @override
  Map<String, dynamic> start(Map<String, dynamic> request) =>
      FFIBridge.startFolderSync(request);

  @override
  Map<String, dynamic> poll(String runId) => FFIBridge.pollFolderSync(runId);

  @override
  Map<String, dynamic> cancel(String runId) =>
      FFIBridge.cancelFolderSync(runId);
}

/// Starts rclone Copy runs for [SyncPair]s and persists their lifecycle.
///
/// The Go engine currently implements Copy only. Mirror/Move/Two-way are
/// rejected here until their safety features (trash, bisync state, conflicts)
/// are wired, so the UI can never silently run a half-implemented mode.
class FolderSyncRunner {
  FolderSyncRunner({
    required SyncPairService pairs,
    required ConnectionService connections,
    required RepositoryConfigService repositories,
    FolderSyncBackend backend = const FfiFolderSyncBackend(),
    Duration pollInterval = const Duration(milliseconds: 500),
  }) : _pairs = pairs,
       _connections = connections,
       _repositories = repositories,
       _backend = backend,
       _pollInterval = pollInterval;

  final SyncPairService _pairs;
  final ConnectionService _connections;
  final RepositoryConfigService _repositories;
  final FolderSyncBackend _backend;
  final Duration _pollInterval;

  final Map<String, String> _activeRunIds = {};
  final Map<String, SyncRun> _lastRuns = {};

  bool isRunning(String pairId) => _activeRunIds.containsKey(pairId);

  SyncRun? lastRun(String pairId) => _lastRuns[pairId];

  Future<SyncRun> start(
    String pairId, {
    bool dryRun = false,
    String trigger = 'manual',
  }) async {
    if (_activeRunIds.containsKey(pairId)) {
      throw const FolderSyncException(
        'ALREADY_RUNNING',
        'A sync run is already active for this pair.',
      );
    }

    final pair = await _pairs.get(pairId);
    if (pair == null) {
      throw const FolderSyncException('PAIR_NOT_FOUND', 'Sync pair not found.');
    }
    if (!pair.enabled) {
      throw const FolderSyncException(
        'PAIR_DISABLED',
        'This sync pair is disabled.',
      );
    }
    if (pair.mode != SyncMode.copy) {
      throw FolderSyncException(
        'MODE_NOT_READY',
        'Only Copy is available in this build. '
            '${pair.mode.name} is blocked until its safety features land.',
      );
    }
    if (pair.encryptionMode != 'none') {
      throw const FolderSyncException(
        'ENCRYPTION_NOT_CONFIGURED',
        'Encrypted folder sync is not wired yet. '
            'Enable a local test pair with encryption set to none, or wait for '
            'the crypt-engine phase. Refusing to upload plaintext.',
      );
    }
    if (pair.sources.isEmpty || pair.destinations.isEmpty) {
      throw const FolderSyncException(
        'NO_ENDPOINTS',
        'The pair needs at least one source and one destination.',
      );
    }

    final runId = const Uuid().v4();
    final request = await _buildRequest(pair, runId: runId, dryRun: dryRun);
    final run = SyncRun(
      id: runId,
      pairId: pair.id,
      triggerType: trigger,
      mode: pair.mode,
      dryRun: dryRun,
      status: SyncRunStatus.running,
      startedAt: DateTime.now(),
    );

    _activeRunIds[pairId] = runId;
    _lastRuns[pairId] = run;
    await _pairs.saveRun(run);
    await _pairs.save(pair.copyWith(status: SyncPairStatus.syncing));

    final response = _backend.start(request);
    if (response['success'] != true) {
      _activeRunIds.remove(pairId);
      final failed = run.copyWith(
        status: SyncRunStatus.failed,
        finishedAt: DateTime.now(),
        errorMessage: (response['error'] ?? 'Could not start sync').toString(),
      );
      _lastRuns[pairId] = failed;
      await _pairs.saveRun(failed);
      await _pairs.save(
        pair.copyWith(status: SyncPairStatus.error, lastRunId: runId),
      );
      throw FolderSyncException(
        (response['code'] ?? 'SYNC_START_FAILED').toString(),
        (response['error'] ?? 'Could not start sync').toString(),
      );
    }

    unawaited(_poll(pair, runId));
    return run;
  }

  Future<void> cancel(String pairId) async {
    final runId = _activeRunIds[pairId];
    if (runId == null) return;
    final response = _backend.cancel(runId);
    if (response['success'] != true) {
      throw FolderSyncException(
        (response['code'] ?? 'CANCEL_FAILED').toString(),
        (response['error'] ?? 'Could not cancel sync').toString(),
      );
    }
    final run = _lastRuns[pairId] ?? await _pairs.latestRun(pairId);
    if (run != null) {
      final cancelled = run.copyWith(
        status: SyncRunStatus.cancelled,
        finishedAt: DateTime.now(),
      );
      _lastRuns[pairId] = cancelled;
      await _pairs.saveRun(cancelled);
    }
    _activeRunIds.remove(pairId);
    final pair = await _pairs.get(pairId);
    if (pair != null) {
      await _pairs.save(
        pair.copyWith(status: SyncPairStatus.paused, lastRunId: runId),
      );
    }
  }

  Future<Map<String, dynamic>> _buildRequest(
    SyncPair pair, {
    required String runId,
    required bool dryRun,
  }) async {
    final sources = <Map<String, dynamic>>[];
    final destinations = <Map<String, dynamic>>[];
    final registered = <String>{};

    for (final endpoint in pair.sources) {
      sources.add(await _encodeEndpoint(endpoint, registered));
    }
    for (final endpoint in pair.destinations) {
      destinations.add(await _encodeEndpoint(endpoint, registered));
    }

    return {
      'runId': runId,
      'mode': pair.mode.wireValue,
      'sources': sources,
      'destinations': destinations,
      'dryRun': dryRun,
      'filters': pair.filters,
      'includeSourceFolder': pair.includeSourceFolder,
      'maxDelete': pair.maxDeleteCount,
      'conflictSuffix': pair.conflictSuffix,
    };
  }

  Future<Map<String, dynamic>> _encodeEndpoint(
    SyncEndpoint endpoint,
    Set<String> registered,
  ) async {
    if (endpoint.kind == 'local') {
      final path = (endpoint.localPath ?? endpoint.path).trim();
      if (path.isEmpty) {
        throw const FolderSyncException(
          'EMPTY_SOURCE_PATH',
          'A local sync folder is missing.',
        );
      }
      return {'remote': '', 'path': path};
    }

    final connectionId = endpoint.connectionId?.trim();
    var remote = endpoint.remoteName?.trim() ?? '';
    if (connectionId != null && connectionId.isNotEmpty) {
      final connection = await _connections.getConnection(connectionId);
      if (connection == null) {
        throw FolderSyncException(
          'CONNECTION_NOT_FOUND',
          'Backend connection $connectionId was not found.',
        );
      }
      remote = connection.id;
      if (registered.add(remote)) {
        final decoded = jsonDecode(connection.rcloneConfig);
        if (decoded is! Map) {
          throw const FolderSyncException(
            'INVALID_CONNECTION',
            'The backend connection has invalid rclone config.',
          );
        }
        final config = <String, String>{};
        decoded.forEach((key, value) {
          config[key.toString()] = value.toString();
        });
        final result = await FFIBridge.registerRemote(remote, config);
        if (result['success'] != true) {
          throw FolderSyncException(
            (result['code'] ?? 'CONNECTION_REGISTER_FAILED').toString(),
            (result['error'] ?? 'Could not register backend connection')
                .toString(),
          );
        }
      }
    }
    if (remote.isEmpty) {
      throw const FolderSyncException(
        'REMOTE_NOT_CONFIGURED',
        'A remote sync endpoint is missing its connection.',
      );
    }
    return {'remote': remote, 'path': endpoint.path.trim()};
  }

  Future<void> _poll(SyncPair pair, String runId) async {
    var run =
        _lastRuns[pair.id] ??
        SyncRun(
          id: runId,
          pairId: pair.id,
          mode: pair.mode,
          status: SyncRunStatus.running,
          startedAt: DateTime.now(),
        );

    try {
      while (_activeRunIds[pair.id] == runId) {
        await Future<void>.delayed(_pollInterval);
        final response = _backend.poll(runId);
        if (response['success'] != true) {
          throw FolderSyncException(
            (response['code'] ?? 'POLL_FAILED').toString(),
            (response['error'] ?? 'Could not poll sync run').toString(),
          );
        }
        final data = response['data'];
        if (data is! Map) continue;
        final status = _parseStatus(data['status']);
        run = run.copyWith(
          status: status,
          finishedAt: status.isTerminal ? DateTime.now() : null,
          heartbeatAt: DateTime.now(),
          statsJson: jsonEncode(Map<String, dynamic>.from(data)),
          errorMessage: (data['error'] as String?)?.trim().isEmpty == true
              ? null
              : data['error'] as String?,
        );
        _lastRuns[pair.id] = run;
        await _pairs.saveRun(run);

        if (status.isTerminal) {
          _activeRunIds.remove(pair.id);
          final pairStatus = switch (status) {
            SyncRunStatus.success => SyncPairStatus.idle,
            SyncRunStatus.cancelled => SyncPairStatus.paused,
            _ => SyncPairStatus.error,
          };
          await _pairs.save(
            pair.copyWith(status: pairStatus, lastRunId: runId),
          );
          return;
        }
      }
    } on Object catch (error, stackTrace) {
      debugPrint('[FolderSyncRunner] poll failed: $error\n$stackTrace');
      _activeRunIds.remove(pair.id);
      final failed = run.copyWith(
        status: SyncRunStatus.failed,
        finishedAt: DateTime.now(),
        errorMessage: error.toString(),
      );
      _lastRuns[pair.id] = failed;
      await _pairs.saveRun(failed);
      await _pairs.save(
        pair.copyWith(status: SyncPairStatus.error, lastRunId: runId),
      );
    }
  }

  SyncRunStatus _parseStatus(Object? raw) {
    return SyncRunStatus.fromWire(raw);
  }

  /// Kept for future scheduling; currently only used to load the repository
  /// so a pair cannot point at a deleted repository.
  Future<bool> repositoryExists(String repositoryId) async {
    return (await _repositories.getRepository(repositoryId)) != null;
  }
}

extension on SyncRunStatus {
  bool get isTerminal =>
      this == SyncRunStatus.success ||
      this == SyncRunStatus.failed ||
      this == SyncRunStatus.cancelled ||
      this == SyncRunStatus.interrupted;
}

@Riverpod(keepAlive: true)
SyncPairService syncPairService(Ref ref) {
  return SyncPairService(ref.watch(appDatabaseProvider));
}

@Riverpod(keepAlive: true)
FolderSyncRunner folderSyncRunner(Ref ref) {
  return FolderSyncRunner(
    pairs: ref.watch(syncPairServiceProvider),
    connections: ref.watch(connectionServiceProvider),
    repositories: ref.watch(repositoryConfigServiceProvider),
  );
}
