import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:uuid/uuid.dart';

import '../../../core/ffi/bridge_platform.dart';
import '../../../core/ffi/scheduler.dart';
import '../../../core/ffi/scheduler_transport.dart';
import '../../../core/utils/retry_write.dart';
import '../../connections/data/connection_service.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../data/sync_pair_service.dart';
import '../domain/sync_conflict.dart';
import '../domain/sync_empty_side.dart';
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
    FolderSyncBackend backend = const FfiFolderSyncBackend(),
    SchedulerTransport? scheduler,
    Duration pollInterval = const Duration(milliseconds: 500),
  }) : _pairs = pairs,
       _connections = connections,
       _repositories = repositories,
       _backend = backend,
       _scheduler = scheduler,
       _pollInterval = pollInterval;

  final SyncPairService _pairs;
  final ConnectionService _connections;
  final RepositoryConfigService _repositories;
  final FolderSyncBackend _backend;
  final SchedulerTransport? _scheduler;
  final Duration _pollInterval;

  final Map<String, String> _activeRunIds = {};

  /// The poll of every active run; it completes when the run has ended.
  final Map<String, Future<void>> _polls = {};

  /// Pairs whose conflict is being resolved; a run would change its files.
  final Set<String> _resolving = {};
  final Map<String, SyncRun> _lastRuns = {};

  bool isRunning(String pairId) => _activeRunIds.containsKey(pairId);

  SyncRun? lastRun(String pairId) => _lastRuns[pairId];

  Future<SyncRun> start(
    String pairId, {
    bool dryRun = false,
    String trigger = 'manual',
    bool resync = false,
    String resyncMode = 'newer',
    String? confirmReviewId,
  }) async {
    if (_activeRunIds.containsKey(pairId) || _resolving.contains(pairId)) {
      throw const FolderSyncException(
        'ALREADY_RUNNING',
        'A sync run is already active for this pair.',
      );
    }
    // Taken before the first wait, so a second start cannot pass meanwhile.
    final runId = const Uuid().v4();
    _activeRunIds[pairId] = runId;
    try {
      return await _start(
        pairId,
        runId,
        dryRun: dryRun,
        trigger: trigger,
        resync: resync,
        resyncMode: resyncMode,
        confirmReviewId: confirmReviewId,
      );
    } on Object {
      _activeRunIds.remove(pairId);
      rethrow;
    }
  }

  Future<SyncRun> _start(
    String pairId,
    String runId, {
    required bool dryRun,
    required String trigger,
    required bool resync,
    required String resyncMode,
    required String? confirmReviewId,
  }) async {
    // The syncter CLI or daemon may be running this pair.
    if ((await _pairs.latestRun(pairId))?.isLive ?? false) {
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

    final request = await _buildRequest(
      pair,
      runId: runId,
      dryRun: dryRun,
      resync: resync,
      resyncMode: resyncMode,
      confirmReviewId: confirmReviewId,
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

    _lastRuns[pairId] = run;
    await _pairs.saveRun(run);
    await _pairs.updateRunState(pairId, SyncPairStatus.syncing);

    Map<String, dynamic> response;
    try {
      response = _backend.start(request);
    } on Object catch (error) {
      await _saveFailure(run, error.toString());
      throw FolderSyncException('SYNC_START_FAILED', error.toString());
    }
    if (response['success'] != true) {
      final message = (response['error'] ?? 'Could not start sync').toString();
      await _saveFailure(run, message);
      throw FolderSyncException(
        (response['code'] ?? 'SYNC_START_FAILED').toString(),
        message,
      );
    }

    _polls[pairId] = _poll(pair, run).whenComplete(() {
      _activeRunIds.remove(pairId);
      _polls.remove(pairId);
    });
    return run;
  }

  /// Stops the run of a pair, whoever started it, and returns once it ended.
  Future<void> cancel(String pairId) async {
    final runId = _activeRunIds[pairId];
    if (runId == null) return _cancelElsewhere(pairId);
    final response = _backend.cancel(runId);
    if (response['success'] != true) {
      throw FolderSyncException(
        (response['code'] ?? 'CANCEL_FAILED').toString(),
        (response['error'] ?? 'Could not cancel sync').toString(),
      );
    }
    // The pair stays taken until the engine has stopped, so a new run cannot
    // overlap the old one. A slow stop goes on in the background.
    await _polls[pairId]?.timeout(cancelWait, onTimeout: () {});
  }

  /// How long [cancel] waits for the engine to stop.
  @visibleForTesting
  static Duration cancelWait = const Duration(seconds: 10);

  Future<void> _cancelElsewhere(String pairId) async {
    final latest = await _pairs.latestRun(pairId);
    if (latest == null || !latest.isLive) {
      await _pairs.settleKilledRuns(pairId);
      return;
    }
    try {
      if (_scheduler?.cancel(pairId).cancelled ?? false) return;
    } on SchedulerException catch (error) {
      debugPrint('[FolderSyncRunner] scheduler cancel failed: ${error.code}');
    }
    throw const FolderSyncException(
      'RUNS_ELSEWHERE',
      'This sync was started outside the app. Stop it where it was started.',
    );
  }

  Future<Map<String, dynamic>> _buildRequest(
    SyncPair pair, {
    required String runId,
    required bool dryRun,
    required bool resync,
    required String resyncMode,
    String? confirmReviewId,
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
    String? workdir;
    String? stateDir;
    try {
      workdir = await createBisyncWorkdir(pair.id);
      stateDir = await createSyncStateDir(pair.id);
    } on Object {
      // Unit tests and platforms without app storage still run copy/mirror/move;
      // their saved-files guard stays in process memory.
      if (twoWay) rethrow;
    }
    return {
      'runId': runId,
      'mode': pair.mode.wireValue,
      'sources': sources,
      'destinations': destinations,
      'dryRun': dryRun,
      'filters': pair.filters,
      'exclude_rules': pair.excludeRules.toJson(),
      'includeSourceFolder': twoWay ? false : pair.includeSourceFolder,
      'maxDelete': twoWay ? pair.maxDeletePercent.round() : pair.maxDeleteCount,
      'conflictSuffix': pair.conflictSuffix,
      'trashPath': pair.trashEnabled ? pair.trashPath : '',
      'trashRetentionDays': pair.trashEnabled ? pair.trashRetentionDays : 0,
      // The confirm runs the reviewed sync once past the empty-side guard;
      // a dry run never consumes the saved review (contract section 9).
      if (confirmReviewId != null && confirmReviewId.isNotEmpty && !dryRun)
        'confirmReviewId': confirmReviewId,
      if (stateDir != null) 'stateDir': stateDir,
      if (twoWay) ...{
        'resync': resync,
        'resyncMode': resync ? resyncMode : 'none',
        'conflictResolve': _conflictResolve(pair.conflictPolicy),
        'conflictLoser': 'num',
        'workdir': workdir!,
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

  /// A fresh crypt password, passed once to the engine and never kept here.
  static String _newCryptKey() {
    final random = Random.secure();
    return base64Url.encode(List<int>.generate(32, (_) => random.nextInt(256)));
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
    final basePath = base['path'] as String;
    if (baseRemote.isEmpty) {
      throw const FolderSyncException(
        'ENCRYPTION_REQUIRES_REMOTE',
        'Encrypted sync requires a remote backend connection.',
      );
    }

    final answer = await FFIBridge.folderSyncCryptRemote({
      'pairId': pair.id,
      'index': index,
      'remote': baseRemote,
      'path': basePath,
    });
    if (answer != null) {
      final data = answer['data'];
      final remote = data is Map ? data['remote'] : null;
      if (answer['success'] == true && remote is String && remote.isNotEmpty) {
        return {'remote': remote, 'path': ''};
      }
      throw FolderSyncException(
        (answer['code'] ?? 'ENCRYPTION_SETUP_FAILED').toString(),
        (answer['error'] ?? 'Could not set up encrypted destination')
            .toString(),
      );
    }

    // shortcut: an engine without that call keeps the key made here, remove
    // the rest of this method once every build ships with it.
    final cryptRemote =
        'syncter_${pair.id.replaceAll(RegExp('[^A-Za-z0-9_]'), '_')}_'
        '${index}_crypt';
    // The crypt key lives in the engine's key store as this remote's login.
    // Reuse it when present; only a missing login makes a new key. Any other
    // failure stops here, so an existing key is never replaced.
    final existing = await FFIBridge.registerRemoteByLogin(cryptRemote);
    if (existing['success'] == true) return {'remote': cryptRemote, 'path': ''};
    if (existing['code'] != 'LOGIN_NOT_FOUND') {
      throw FolderSyncException(
        (existing['code'] ?? 'ENCRYPTION_SETUP_FAILED').toString(),
        (existing['error'] ?? 'Could not set up encrypted destination')
            .toString(),
      );
    }

    final remoteSpec = basePath.isEmpty
        ? '$baseRemote:'
        : '$baseRemote:$basePath';
    final result = await FFIBridge.registerRemote(cryptRemote, {
      'type': 'crypt',
      'remote': remoteSpec,
      'password': _newCryptKey(),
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
      final path = endpoint.localPath ?? endpoint.path;
      if (path.trim().isEmpty) {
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
        // The engine holds the connection's login; no secret is sent here.
        final result = await FFIBridge.registerRemoteByLogin(remote);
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
    return {'remote': remote, 'path': endpoint.path};
  }

  /// Records a run that could not start or could not be followed.
  Future<void> _saveFailure(SyncRun run, String message) async {
    final failed = run.copyWith(
      status: SyncRunStatus.failed,
      finishedAt: DateTime.now(),
      errorMessage: message,
    );
    _lastRuns[run.pairId] = failed;
    await _saveEnd(failed, SyncPairStatus.error);
  }

  /// The end of a run. The run turns terminal last: the background wait stops
  /// on it and releases the database, so the pair must be saved first.
  Future<void> _saveEnd(
    SyncRun run,
    SyncPairStatus status, {
    bool? needsResync,
  }) async {
    await retryWrite(
      '[FolderSyncRunner] pair state',
      () => _pairs.updateRunState(
        run.pairId,
        status,
        // A dry run copied nothing, so it is not the pair's first run.
        lastRunId: run.dryRun ? null : run.id,
        needsResync: needsResync,
      ),
    );
    await retryWrite('[FolderSyncRunner] run', () => _pairs.saveRun(run));
  }

  Future<void> _poll(SyncPair pair, SyncRun started) async {
    var run = started;
    // Poll quickly at first, then back off to _pollInterval: an unchanged
    // folder syncs in tens of milliseconds, and a fixed 500 ms poll made
    // every such run look half a second slow.
    var delay = const Duration(milliseconds: 50);
    try {
      while (true) {
        await Future<void>.delayed(delay);
        delay = nextPollDelay(delay, _pollInterval);
        final response = _backend.poll(run.id);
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
        if (!status.isTerminal) {
          try {
            await _pairs.saveRun(run);
          } on Object catch (error) {
            // A missed heartbeat is harmless. Giving up here would leave the
            // engine syncing with nobody following it.
            debugPrint(
              '[FolderSyncRunner] heartbeat not saved: ${error.runtimeType}',
            );
          }
          continue;
        }

        await retryWrite(
          '[FolderSyncRunner] conflicts',
          () => _recordConflicts(pair, run, data),
        );
        final needsResync = (run.errorMessage ?? '').toUpperCase().contains(
          'NEEDS_RESYNC',
        );
        final succeeded = status == SyncRunStatus.success;
        final before = switch (pair.status) {
          SyncPairStatus.syncing ||
          SyncPairStatus.scanning => SyncPairStatus.idle,
          final status => status,
        };
        await _saveEnd(
          run,
          switch (status) {
            // A dry run says nothing about the state of the files.
            SyncRunStatus.success ||
            SyncRunStatus.cancelled when run.dryRun => before,
            SyncRunStatus.success => SyncPairStatus.idle,
            SyncRunStatus.cancelled => SyncPairStatus.paused,
            _ when needsResync => SyncPairStatus.needsResync,
            _ => SyncPairStatus.error,
          },
          needsResync: succeeded && !run.dryRun
              ? false
              : needsResync
              ? true
              : null,
        );
        return;
      }
    } on Object catch (error, stackTrace) {
      final logDetail = error is FolderSyncException
          ? error.code
          : error.runtimeType;
      debugPrint('[FolderSyncRunner] poll failed: $logDetail\n$stackTrace');
      await _saveFailure(run, _folderSyncErrorMessage(error));
    }
  }

  /// Keeps one row per file that changed on both sides. A run that found
  /// fewer files than before closes the rows of the others.
  Future<void> _recordConflicts(SyncPair pair, SyncRun run, Map data) async {
    if (run.dryRun) return;
    final raw = data['conflicts'];
    if (raw is! List &&
        (pair.mode != SyncMode.twoWay || run.status != SyncRunStatus.success)) {
      return;
    }
    final marker = pair.conflictSuffix.trim().isEmpty
        ? '.syncter-conflict'
        : pair.conflictSuffix;
    final newest = <String, SyncConflict>{};
    for (final entry in raw is List ? raw : const <Object?>[]) {
      if (entry is! Map) continue;
      final path = (entry['path'] ?? '').toString();
      final side = (entry['side'] ?? '').toString().trim();
      if (path.trim().isEmpty || side.isEmpty) continue;
      final named = (entry['original'] ?? '').toString();
      final original = named.isNotEmpty
          ? named
          : syncConflictOriginal(path, marker);
      final known = newest[original];
      if (known != null && _copyNumber(known.path) >= _copyNumber(path)) {
        continue;
      }
      newest[original] = SyncConflict(
        id: '${pair.id}:$original',
        pairId: pair.id,
        runId: run.id,
        path: path,
        localMetaJson: jsonEncode({'side': side}),
      );
    }
    await _pairs.replaceConflicts(
      pair.id,
      newest,
      originalOf: (path) => syncConflictOriginal(path, marker),
      complete: run.status == SyncRunStatus.success,
    );
  }

  /// The number at the end of a conflict copy: the higher, the newer.
  static int _copyNumber(String path) =>
      int.tryParse(RegExp(r'\d*$').firstMatch(path)![0]!) ?? 0;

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
    const busy = FolderSyncException(
      'ALREADY_RUNNING',
      'This pair is syncing. Choose again when it is done.',
    );
    if (_activeRunIds.containsKey(pairId) || !_resolving.add(pairId)) {
      throw busy;
    }
    try {
      if ((await _pairs.latestRun(pairId))?.isLive ?? false) throw busy;
      final pair = await _pairs.get(pairId);
      if (pair == null) {
        throw const FolderSyncException(
          'PAIR_NOT_FOUND',
          'Sync pair not found.',
        );
      }
      if (pair.sources.isEmpty || pair.destinations.isEmpty) {
        throw const FolderSyncException(
          'NO_ENDPOINTS',
          'The pair has no source or destination.',
        );
      }

      // The same two folders a two-way run uses: the source folder's name is
      // never added to the destination.
      final registered = <String>{};
      final response = await FFIBridge.resolveFolderSyncConflict({
        'source': await _encodeEndpoint(pair.sources.first, registered),
        'destination': await _encodeDestination(
          pair,
          pair.destinations.first,
          0,
          registered,
        ),
        'path': conflict.path,
        'choice': choice,
        'conflictSuffix': pair.conflictSuffix,
      });
      if (response['success'] != true) {
        throw FolderSyncException(
          (response['code'] ?? 'CONFLICT_RESOLVE_FAILED').toString(),
          (response['error'] ?? 'Could not resolve conflict').toString(),
        );
      }
      await _pairs.resolveConflict(conflict.id, choice);
    } finally {
      _resolving.remove(pairId);
    }
  }

  /// The saved empty-side review of [pairId]'s state dir, read back through
  /// the engine's `SyncLoadReview`. The app polls its own runs and stores the
  /// review in `stats_json`; a stop the app did not run itself (daemon or
  /// scheduled run) is read from disk here (contract section 9). Null when
  /// there is no saved review or no app storage.
  Future<SyncEmptySideReview?> loadReview(String pairId) async {
    try {
      final response = FFIBridge.loadFolderSyncReview(
        await createSyncStateDir(pairId),
      );
      if (response['success'] != true) return null;
      final data = response['data'];
      return data is Map ? SyncEmptySideReview.tryParse(data) : null;
    } on Object catch (error) {
      debugPrint('[FolderSyncRunner] load review failed: $error');
      return null;
    }
  }

  /// Kept for future scheduling; currently only used to load the repository
  /// so a pair cannot point at a deleted repository.
  Future<bool> repositoryExists(String repositoryId) async {
    return (await _repositories.getRepository(repositoryId)) != null;
  }
}

/// Formats a folder-sync failure with its stable code prefix so the run
/// record and screens can map it without parsing raw rclone text.
String _folderSyncErrorMessage(Object error) {
  if (error is FolderSyncException) {
    return error.code.isEmpty
        ? error.message
        : '${error.code}: ${error.message}';
  }
  return error.toString();
}

/// Reads the stable leading code from a stored run error message, or null.
String? folderSyncErrorCode(String? message) {
  final text = message?.trim();
  if (text == null || text.isEmpty) return null;
  final index = text.indexOf(':');
  final head = index < 0 ? text : text.substring(0, index);
  final code = head.trim();
  return RegExp(r'^[A-Z][A-Z0-9_]+$').hasMatch(code) ? code : null;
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
    scheduler: kIsWeb ? null : ref.watch(schedulerTransportProvider),
  );
}
