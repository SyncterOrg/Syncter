import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:uuid/uuid.dart';

import '../../../core/ffi/bridge_platform.dart';
import '../../../core/vault/vault_providers.dart';
import '../../../core/vault/vault_service.dart';
import '../../connections/data/connection_service.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../data/sync_pair_service.dart';
import '../domain/sync_conflict.dart';
import '../domain/sync_endpoint.dart';
import '../domain/sync_enums.dart';
import '../domain/sync_pair.dart';
import '../domain/sync_run.dart';
import 'folder_sync_workdir.dart';

part 'folder_sync_runner.g.dart';

/// Raised when a sync pair cannot be started. [code] is stable for UI mapping.
class FolderSyncException implements Exception {
  const FolderSyncException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => message;
}

/// The poll delay after [current]: doubles up to [max]. The stored delay
/// itself must stay capped: doubling it on every poll overflowed Dart's
/// 64-bit int after ~48 polls (about 25 s into a run), and the negative or
/// zero delay that followed turned the poll into a busy loop of FFI calls
/// and database writes for the rest of the run.
@visibleForTesting
Duration nextPollDelay(Duration current, Duration max) {
  if (current >= max) return max;
  final next = current * 2;
  return next > max ? max : next;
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
    required VaultService vault,
    FolderSyncBackend backend = const FfiFolderSyncBackend(),
    Duration pollInterval = const Duration(milliseconds: 500),
  }) : _pairs = pairs,
       _connections = connections,
       _repositories = repositories,
       _vault = vault,
       _backend = backend,
       _pollInterval = pollInterval;

  final SyncPairService _pairs;
  final ConnectionService _connections;
  final RepositoryConfigService _repositories;
  final VaultService _vault;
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
    bool resync = false,
    String resyncMode = 'newer',
  }) async {
    if (_activeRunIds.containsKey(pairId)) {
      throw const FolderSyncException(
        'ALREADY_RUNNING',
        'A sync run is already active for this pair.',
      );
    }

    // The syncter CLI or daemon may be running this pair; its runs write a
    // heartbeat every poll. A stale 'running' row is a crashed run.
    final latest = await _pairs.latestRun(pairId);
    if (latest != null &&
        latest.status == SyncRunStatus.running &&
        (latest.heartbeatAt ?? latest.startedAt).isAfter(
          DateTime.now().subtract(const Duration(seconds: 30)),
        )) {
      throw const FolderSyncException(
        'ALREADY_RUNNING',
        'Another Syncter process is already syncing this pair.',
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
    if (pair.mode == SyncMode.twoWay &&
        (pair.sources.length != 1 || pair.destinations.length != 1)) {
      throw const FolderSyncException(
        'TWO_WAY_ENDPOINTS',
        'Two-way requires exactly one source and one destination.',
      );
    }
    if (pair.mode != SyncMode.copy && !pair.trashEnabled) {
      throw const FolderSyncException(
        'TRASH_REQUIRED',
        'Mirror/Move/Two-way can replace files. Enable trash before running.',
      );
    }
    if (pair.sources.isEmpty || pair.destinations.isEmpty) {
      throw const FolderSyncException(
        'NO_ENDPOINTS',
        'The pair needs at least one source and one destination.',
      );
    }

    final runId = const Uuid().v4();
    final request = await _buildRequest(
      pair,
      runId: runId,
      dryRun: dryRun,
      resync: resync,
      resyncMode: resyncMode,
    );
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

    Map<String, dynamic> response;
    try {
      response = _backend.start(request);
    } on Object catch (error) {
      await _failStart(pair, run, runId, error.toString());
      throw FolderSyncException('SYNC_START_FAILED', error.toString());
    }
    if (response['success'] != true) {
      final message = (response['error'] ?? 'Could not start sync').toString();
      await _failStart(pair, run, runId, message);
      throw FolderSyncException(
        (response['code'] ?? 'SYNC_START_FAILED').toString(),
        message,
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
    required bool resync,
    required String resyncMode,
  }) async {
    final sources = <Map<String, dynamic>>[];
    final destinations = <Map<String, dynamic>>[];
    final registered = <String>{};

    for (final endpoint in pair.sources) {
      sources.add(await _encodeEndpoint(endpoint, registered));
    }
    var destinationIndex = 0;
    for (final endpoint in pair.destinations) {
      destinations.add(
        await _encodeDestination(
          pair,
          endpoint,
          destinationIndex++,
          registered,
        ),
      );
    }

    final twoWay = pair.mode == SyncMode.twoWay;
    return {
      'runId': runId,
      'mode': pair.mode.wireValue,
      'sources': sources,
      'destinations': destinations,
      'dryRun': dryRun,
      'filters': pair.filters,
      'includeSourceFolder': twoWay ? false : pair.includeSourceFolder,
      'maxDelete': twoWay ? pair.maxDeletePercent.round() : pair.maxDeleteCount,
      'conflictSuffix': pair.conflictSuffix,
      'trashPath': pair.trashEnabled ? pair.trashPath : '',
      'trashRetentionDays': pair.trashEnabled ? pair.trashRetentionDays : 0,
      if (twoWay) ...{
        'resync': resync,
        'resyncMode': resync ? resyncMode : 'none',
        'conflictResolve': _conflictResolve(pair.conflictPolicy),
        'conflictLoser': 'num',
        'workdir': await _bisyncWorkdir(pair),
        'resilient': true,
        'recover': true,
        'maxLockSeconds': 120,
      },
    };
  }

  String _conflictResolve(String policy) {
    return switch (policy.trim().toLowerCase()) {
      'newer' => 'newer',
      'source' => 'path1',
      'destination' || 'dest' => 'path2',
      _ => 'none',
    };
  }

  Future<String> _bisyncWorkdir(SyncPair pair) {
    return createBisyncWorkdir(pair.id);
  }

  Future<Map<String, dynamic>> _encodeDestination(
    SyncPair pair,
    SyncEndpoint endpoint,
    int index,
    Set<String> registered,
  ) async {
    final base = await _encodeEndpoint(endpoint, registered);
    final encryption = pair.encryptionMode.trim().toLowerCase();
    if (encryption == 'none') return base;
    if (encryption != 'required' && encryption != 'crypt') {
      throw FolderSyncException(
        'UNKNOWN_ENCRYPTION_MODE',
        'Unknown encryption mode "${pair.encryptionMode}".',
      );
    }

    final baseRemote = (base['remote'] as String).trim();
    final basePath = (base['path'] as String).trim();
    if (baseRemote.isEmpty) {
      throw const FolderSyncException(
        'ENCRYPTION_REQUIRES_REMOTE',
        'Encrypted sync requires a remote backend connection.',
      );
    }

    final keyName = 'folder_sync_crypt_key::${pair.id}';
    var key = _vault.setting(keyName)?.toString().trim();
    if (key == null || key.isEmpty) {
      if (!_vault.isUnlocked) {
        throw const FolderSyncException(
          'VAULT_LOCKED',
          'Unlock the vault to create the folder-sync encryption key.',
        );
      }
      key = _vault.generateBackupKey();
      await _vault.setSetting(keyName, key);
    }

    final cryptRemote =
        'syncter_${pair.id.replaceAll(RegExp('[^A-Za-z0-9_]'), '_')}_'
        '${index}_crypt';
    final remoteSpec = basePath.isEmpty
        ? '$baseRemote:'
        : '$baseRemote:$basePath';
    final result = await FFIBridge.registerRemote(cryptRemote, {
      'type': 'crypt',
      'remote': remoteSpec,
      'password': key,
      'filename_encryption': 'standard',
      'directory_name_encryption': 'true',
      'filename_encoding': 'base64',
      'suffix': 'none',
    });
    if (result['success'] != true) {
      throw FolderSyncException(
        (result['code'] ?? 'ENCRYPTION_SETUP_FAILED').toString(),
        (result['error'] ?? 'Could not set up encrypted destination')
            .toString(),
      );
    }
    return {'remote': cryptRemote, 'path': ''};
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

  Future<void> _failStart(
    SyncPair pair,
    SyncRun run,
    String runId,
    String message,
  ) async {
    _activeRunIds.remove(pair.id);
    final failed = run.copyWith(
      status: SyncRunStatus.failed,
      finishedAt: DateTime.now(),
      errorMessage: message,
    );
    _lastRuns[pair.id] = failed;
    await _pairs.saveRun(failed);
    await _pairs.save(
      pair.copyWith(status: SyncPairStatus.error, lastRunId: runId),
    );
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

    // Poll quickly at first, then back off to _pollInterval: an unchanged
    // folder syncs in tens of milliseconds, and a fixed 500 ms poll made
    // every such run look half a second slow.
    var delay = const Duration(milliseconds: 50);
    try {
      while (_activeRunIds[pair.id] == runId) {
        await Future<void>.delayed(delay);
        delay = nextPollDelay(delay, _pollInterval);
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
          await _recordConflicts(pair, runId, data);
          _activeRunIds.remove(pair.id);
          final failedText = (run.errorMessage ?? '').toUpperCase();
          final needsResync = failedText.contains('NEEDS_RESYNC');
          final pairStatus = switch (status) {
            SyncRunStatus.success => SyncPairStatus.idle,
            SyncRunStatus.cancelled => SyncPairStatus.paused,
            _ when needsResync => SyncPairStatus.needsResync,
            _ => SyncPairStatus.error,
          };
          await _pairs.save(
            pair.copyWith(
              status: pairStatus,
              lastRunId: runId,
              needsResync: status == SyncRunStatus.success
                  ? false
                  : (needsResync || pair.needsResync),
            ),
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

  Future<void> _recordConflicts(SyncPair pair, String runId, Map data) async {
    final raw = data['conflicts'];
    if (raw is! List) return;
    for (final entry in raw) {
      if (entry is! Map) continue;
      final path = (entry['path'] ?? '').toString().trim();
      final side = (entry['side'] ?? '').toString().trim();
      if (path.isEmpty || side.isEmpty) continue;
      final conflict = SyncConflict(
        id: '${pair.id}:$side:$path',
        pairId: pair.id,
        runId: runId,
        path: path,
        localMetaJson: jsonEncode({'side': side}),
        remoteMetaJson: '{}',
      );
      await _pairs.saveConflict(conflict);
    }
  }

  SyncRunStatus _parseStatus(Object? raw) {
    return SyncRunStatus.fromWire(raw);
  }

  /// Promotes the chosen conflict copy to the original path on both endpoints
  /// and removes the sibling conflict files.
  Future<void> resolveConflict(
    String pairId,
    SyncConflict conflict,
    String choice,
  ) async {
    if (choice != 'local' && choice != 'remote' && choice != 'both') {
      throw const FolderSyncException(
        'INVALID_CONFLICT_CHOICE',
        'Conflict choice must be local, remote or both.',
      );
    }
    final pair = await _pairs.get(pairId);
    if (pair == null) {
      throw const FolderSyncException('PAIR_NOT_FOUND', 'Sync pair not found.');
    }
    if (pair.sources.isEmpty || pair.destinations.isEmpty) {
      throw const FolderSyncException(
        'NO_ENDPOINTS',
        'The pair has no source or destination.',
      );
    }

    final registered = <String>{};
    final source = await _encodeEndpoint(pair.sources.first, registered);
    final sourcePath = (source['path'] as String).trim();
    final destination = pair.destinations.first;
    final destinationPath = _combineDestinationPath(
      destination.path,
      sourcePath,
      pair.includeSourceFolder,
    );
    final mappedDestination = await _encodeDestination(
      pair,
      destination.copyWith(path: destinationPath),
      0,
      registered,
    );

    final response = await Future<Map<String, dynamic>>.value(
      FFIBridge.resolveFolderSyncConflict({
        'source': source,
        'destination': mappedDestination,
        'path': conflict.path,
        'choice': choice,
        'conflictSuffix': pair.conflictSuffix,
      }),
    );
    if (response['success'] != true) {
      throw FolderSyncException(
        (response['code'] ?? 'CONFLICT_RESOLVE_FAILED').toString(),
        (response['error'] ?? 'Could not resolve conflict').toString(),
      );
    }
    await _pairs.resolveConflict(conflict.id, choice);
  }

  String _combineDestinationPath(
    String destinationPath,
    String sourcePath,
    bool includeSourceFolder,
  ) {
    final dest = p.posix.normalize(
      destinationPath.trim().replaceAll('\\', '/'),
    );
    final cleanedDest = dest == '.' ? '' : dest;
    if (!includeSourceFolder) return cleanedDest;
    final base = p.posix.basename(sourcePath.replaceAll('\\', '/'));
    if (base == '.' || base == '/') return cleanedDest;
    return cleanedDest.isEmpty ? base : p.posix.join(cleanedDest, base);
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
FolderSyncRunner folderSyncRunner(Ref ref) {
  return FolderSyncRunner(
    pairs: ref.watch(syncPairServiceProvider),
    connections: ref.watch(connectionServiceProvider),
    repositories: ref.watch(repositoryConfigServiceProvider),
    vault: ref.watch(vaultServiceProvider),
  );
}
