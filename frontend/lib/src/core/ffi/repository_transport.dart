part of 'repository.dart';

Map<String, dynamic> _resultDataMap(Map<String, dynamic> result) {
  final data = result['data'];
  if (data is Map<String, dynamic>) {
    return data;
  }
  if (data is Map) {
    return Map<String, dynamic>.from(data);
  }
  return Map<String, dynamic>.from(result);
}

DirectoryEntriesResult _directoryEntriesResultFromData(dynamic data) {
  String? treeId;
  late final List<Map<String, dynamic>> entries;

  if (data is Map) {
    treeId = (data['tree_id'] as String?)?.trim();
    final rawEntries = data['entries'];
    entries = List<Map<String, dynamic>>.from(
      (rawEntries as List? ?? const []).map(
        (entry) => Map<String, dynamic>.from(entry as Map),
      ),
    );
  } else {
    entries = List<Map<String, dynamic>>.from(
      (data as List? ?? const []).map(
        (entry) => Map<String, dynamic>.from(entry as Map),
      ),
    );
  }

  if ((treeId == null || treeId.isEmpty) && entries.isNotEmpty) {
    final inferredTreeId = (entries.first['_parent_tree_id'] as String?)
        ?.trim();
    if (inferredTreeId != null && inferredTreeId.isNotEmpty) {
      treeId = inferredTreeId;
    }
  }

  return DirectoryEntriesResult(entries: entries, treeId: treeId);
}

/// Remotes this process has registered from their stored login. The engine
/// keeps the login and refreshes OAuth tokens, so Dart keeps no config.
final class _RemoteLoginRegistry {
  final Set<String> _registered = {};

  /// Marks [remote] registered. `KeyStoreRegisterLogin` registers it itself.
  void markRegistered(String remote) => _registered.add(remote.trim());

  /// Registers [remote] from the login the engine holds for it. [stored] is the
  /// connection's row: it must name a login token. A row with no config is left
  /// to the engine.
  Future<void> ensureRegistered(String remote, String? stored) async {
    final name = remote.trim();
    if (name.isEmpty || name == 'local' || _registered.contains(name)) {
      return;
    }
    final raw = stored?.trim();
    if (raw == null || raw.isEmpty) return;
    if (storageLoginTokenOf(raw) == null) {
      throw const FfiException(
        'Sign in to this storage again.',
        code: 'REMOTE_AUTH_EXPIRED',
      );
    }

    final result = await FFIBridge.registerRemoteByLogin(name);
    _require(result, 'RcloneRegisterRemoteByLogin');
    _registered.add(name);
    _repoLog('registerRemoteByLogin remote=$name');
  }
}

abstract class _RepositoryTransport {
  String get remote;
  String get path;

  bool matches(String otherRemote, String otherPath) {
    return remote == otherRemote.trim() && path == otherPath.trim();
  }

  Future<void> connect({String? serializedRemoteConfig});

  Future<void> initRepository(String backupId);

  Future<List<String>> listSnapshots();

  Future<void> prepareRepository(String backupId);

  Future<List<Map<String, dynamic>>> getSnapshotSummariesBatch(
    List<String> snapshotIDs,
    String backupId,
  );

  Future<Map<String, dynamic>> getSnapshot(String snapshotID, String backupId);

  Future<BackupResult> backup(BackupRequest request);

  Future<BackupProgress> getBackupProgress();

  /// Whether a running backup was told to stop.
  Future<bool> cancelBackup();

  /// Whether running operations of [kind] (an [EngineOperation]) were told
  /// to stop.
  Future<bool> cancelOperation(String kind);

  Future<Map<String, dynamic>> restore(
    String snapshotID,
    String dest,
    String backupId, {
    String overwrite = 'if-changed',
    bool dryRun = false,
    bool delete = false,
    bool confirmDelete = false,
    bool sparse = false,
    List<String> includePaths = const [],
    String resumeFile = '',
  });

  Future<Map<String, dynamic>> check(String backupId, {bool readData = false});

  Future<void> repairIndex(
    String backupId, {
    bool readAllPacks = false,
    bool confirm = false,
  });

  /// `{layout: standard|legacy, upgrade_available: bool}`.
  Future<Map<String, dynamic>> repositoryLayout();

  /// Moves a legacy Syncter repository to the standard restic layout.
  Future<Map<String, dynamic>> upgradeRepositoryLayout(String backupId);

  /// `{active, total, moved}` while [upgradeRepositoryLayout] runs.
  Future<Map<String, dynamic>> upgradeRepositoryLayoutProgress();

  Future<int> unlockRepository(
    String backupId, {
    bool removeAll = false,
    bool confirm = false,
  });

  Future<Map<String, dynamic>> rclonePublicShareLink({
    required String remote,
    required String path,
    required String localPath,
    int expireSeconds,
  });

  Future<Map<String, dynamic>> startWebDav(String password);

  Future<void> stopWebDav();

  Future<Map<String, dynamic>> repairSnapshots({
    required String backupId,
    List<String> snapshotIds,
    bool dryRun,
    bool forget,
    bool confirm,
  });

  Future<Map<String, dynamic>> copyProgress();

  Future<void> cancelCopy();

  Future<Map<String, dynamic>> copySnapshots(SnapshotCopyRequest request);

  Future<List<RepositoryKeyInfo>> listKeys(String backupId);

  Future<String> addKey({
    required String backupId,
    required String newPassword,
    String username,
    String hostname,
  });

  Future<void> removeKey({required String backupId, required String id});

  Future<void> prune(
    String backupId,
    String unusedPercent, {
    bool dryRun = false,
    bool repackCacheableOnly = false,
    bool repackUncompressed = false,
    int maxRepackBytes = 0,
    int smallPackBytes = 0,
  });

  Future<void> disconnect();

  Future<DirectoryEntriesResult> listDir(
    String snapshotID,
    String browseDir,
    String backupId,
  );

  Future<String> extractFile(
    String snapshotID,
    String filePath,
    String backupId,
  );

  Future<Map<String, dynamic>> diffSnapshots({
    required String snapshotId1,
    required String snapshotId2,
    required String backupId,
  });

  Future<List<String>> forgetSnapshots({
    required List<String> snapshotIds,
    required String backupId,
  });

  Future<Map<String, dynamic>> forgetByPolicy({
    required String backupId,
    required Map<String, dynamic> policy,
    Map<String, bool>? groupBy,
    bool dryRun = false,
  });

  Future<Map<String, dynamic>> rewriteSnapshot({
    required String snapshotId,
    required List<String> excludePaths,
    required String backupId,
  });

  Future<String> extractFileWithProgress({
    required String snapshotId,
    required String filePath,
    required String backupId,
    String? parentTreeId,
  });

  Future<Map<String, dynamic>> getExtractProgress();

  Future<Map<String, dynamic>> extractSelection({
    required String snapshotId,
    required List<String> paths,
    required String backupId,
    String? destPath,
  });

  Future<Map<String, dynamic>> extractSnapshotArchive({
    required String snapshotId,
    required String backupId,
  });

  Future<Map<String, dynamic>> restoreSnapshotToDirectory({
    required String snapshotId,
    required String backupId,
    required String directoryHandleToken,
    String? destPath,
  });

  Future<Map<String, dynamic>> exportSnapshotArchive({
    required String snapshotId,
    required String backupId,
    required String outputPath,
  });

  Future<Map<String, dynamic>> getRepoStats(String backupId);
}

/// The native side's one connected repository (Go keeps a single current
/// connection for the whole app); see [ConnectionLock].
final _nativeConnection = ConnectionLock();

final class _BridgeRepositoryTransport extends _RepositoryTransport {
  _BridgeRepositoryTransport({
    required this.remote,
    required this.path,
    required _RemoteLoginRegistry loginRegistry,
    required bool Function(String remote, String path) isConnectedTo,
  }) : _loginRegistry = loginRegistry,
       _isConnectedTo = isConnectedTo;

  @override
  final String remote;

  @override
  final String path;

  final _RemoteLoginRegistry _loginRegistry;
  final bool Function(String remote, String path) _isConnectedTo;

  @override
  Future<void> connect({String? serializedRemoteConfig}) async {
    final stopwatch = Stopwatch()..start();
    await _loginRegistry.ensureRegistered(remote, serializedRemoteConfig);

    if (_isConnectedTo(remote, path) && _nativeConnection.isCurrent(_key)) {
      _repoLog(
        'connect reuse remote=$remote path=$path elapsed=${stopwatch.elapsedMilliseconds}ms',
      );
      return;
    }

    await _nativeConnection.use(_key, _connectNatively, () async {});

    _repoLog(
      'connect remote=$remote path=$path elapsed=${stopwatch.elapsedMilliseconds}ms',
    );
  }

  String get _key => ConnectionLock.keyFor(remote, path);

  /// Runs [call] with the native side connected to this repository.
  Future<T> _onRepository<T>(Future<T> Function() call) =>
      _nativeConnection.use(_key, _connectNatively, call);

  /// Runs a long call that names this repository in its request: the
  /// native side then uses this repository's own connection, so the call
  /// neither waits for nor holds the shared one (other locations stay
  /// usable during a restore, prune or large download). The Wasm build has
  /// a single connection, so there the call takes the lock.
  Future<T> _onOwnConnection<T>(Future<T> Function() call) {
    if (kIsWeb) return _onRepository(call);
    return runZoned(
      call,
      zoneValues: {
        repositoryTargetZoneKey: <String, String>{
          'remote': remote,
          'path': path,
        },
      },
    );
  }

  /// Connects the native side to this repository. An expired cloud sign-in is
  /// refreshed by the engine, so there is no retry here.
  Future<void> _connectNatively() async {
    final result = await FFIBridge.connect(remote, path);
    _require(result, 'connect');
  }

  @override
  Future<void> initRepository(String backupId) async {
    // Creating a repository also connects the native side to it.
    await _nativeConnection.exclusive(() async {
      final result = await FFIBridge.initRepository(remote, path, backupId);
      _require(result, 'initRepository');
      return _key;
    });
  }

  @override
  Future<List<String>> listSnapshots() async {
    return _onRepository(() async {
      final stopwatch = Stopwatch()..start();
      final result = await FFIBridge.listSnapshots();
      _require(result, 'listSnapshots');
      final data = List<String>.from(result['data'] as List? ?? const []);
      _repoLog(
        'listSnapshots loaded count=${data.length} elapsed=${stopwatch.elapsedMilliseconds}ms',
      );
      return data;
    });
  }

  @override
  Future<void> prepareRepository(String backupId) async {
    return _onRepository(() async {
      final stopwatch = Stopwatch()..start();
      final result = await FFIBridge.prepareRepository(backupId);
      _require(result, 'prepareRepository');
      _repoLog('prepareRepository elapsed=${stopwatch.elapsedMilliseconds}ms');
    });
  }

  @override
  Future<List<Map<String, dynamic>>> getSnapshotSummariesBatch(
    List<String> snapshotIDs,
    String backupId,
  ) async {
    return _onOwnConnection(() async {
      final stopwatch = Stopwatch()..start();
      final resultMap = await FFIBridge.getSnapshotSummariesBatch(
        snapshotIDs,
        backupId,
      );
      _require(resultMap, 'getSnapshotSummariesBatch');
      final result = List<Map<String, dynamic>>.from(
        (resultMap['data'] as List? ?? const []).map(
          (entry) => Map<String, dynamic>.from(entry as Map),
        ),
      );
      _repoLog(
        'getSnapshotSummariesBatch loaded count=${result.length} elapsed=${stopwatch.elapsedMilliseconds}ms',
      );
      return result;
    });
  }

  @override
  Future<Map<String, dynamic>> getSnapshot(
    String snapshotID,
    String backupId,
  ) async {
    return _onRepository(() async {
      final stopwatch = Stopwatch()..start();
      final result = await FFIBridge.getSnapshot(snapshotID, backupId);
      _require(result, 'getSnapshot');
      _repoLog(
        'getSnapshot loaded id=$snapshotID elapsed=${stopwatch.elapsedMilliseconds}ms',
      );
      return Map<String, dynamic>.from(result);
    });
  }

  @override
  Future<BackupResult> backup(BackupRequest request) async {
    // The native side has one connected repository, which another screen
    // can switch between our connect and this call. Naming the target lets
    // it refuse to back up into the wrong repository; reconnect and retry.
    // A backup runs for minutes, so it does not hold the connection (other
    // screens may switch it meanwhile); the native side captures the
    // repository when it starts.
    final payload = {...request.toMap(), 'remote': remote, 'path': path};
    await _onRepository(() async {});
    var result = await FFIBridge.backup(payload);
    if (result['success'] != true && result['code'] == 'CONNECTION_CHANGED') {
      await _onRepository(() async {});
      result = await FFIBridge.backup(payload);
    }
    _require(result, 'backup', allowSkippedSourceData: true);
    return BackupResult.fromData(_resultDataMap(result));
  }

  @override
  Future<BackupProgress> getBackupProgress() async {
    final result = await FFIBridge.getBackupProgress();
    _require(result, 'getBackupProgress');
    return BackupProgress.fromMap(_resultDataMap(result));
  }

  @override
  Future<bool> cancelBackup() async =>
      (await FFIBridge.cancelBackup())['success'] == true;

  @override
  Future<bool> cancelOperation(String kind) async =>
      (await FFIBridge.cancelOperation(kind))['success'] == true;

  @override
  Future<Map<String, dynamic>> restore(
    String snapshotID,
    String dest,
    String backupId, {
    String overwrite = 'if-changed',
    bool dryRun = false,
    bool delete = false,
    bool confirmDelete = false,
    bool sparse = false,
    List<String> includePaths = const [],
    String resumeFile = '',
  }) async {
    return _onOwnConnection(() async {
      final result = await FFIBridge.restoreAdvanced(
        snapshotID: snapshotID,
        dest: dest,
        backupId: backupId,
        overwrite: overwrite,
        dryRun: dryRun,
        delete: delete,
        confirmDelete: confirmDelete,
        sparse: sparse,
        includePaths: includePaths,
        resumeFile: resumeFile,
      );
      _require(result, 'restore');
      return _resultDataMap(result);
    });
  }

  @override
  Future<Map<String, dynamic>> check(
    String backupId, {
    bool readData = false,
  }) async {
    return _onOwnConnection(() async {
      final result = await FFIBridge.checkAdvanced(
        backupId: backupId,
        readData: readData,
      );
      _require(result, 'check');
      return _resultDataMap(result);
    });
  }

  @override
  Future<Map<String, dynamic>> repositoryLayout() async {
    return _onRepository(() async {
      final result = await FFIBridge.repositoryLayout();
      _require(result, 'repositoryLayout');
      return _resultDataMap(result);
    });
  }

  @override
  Future<Map<String, dynamic>> upgradeRepositoryLayout(String backupId) async {
    return _onRepository(() async {
      final result = await FFIBridge.upgradeRepositoryLayout(
        backupId: backupId,
      );
      _require(result, 'upgradeRepositoryLayout');
      return _resultDataMap(result);
    });
  }

  @override
  Future<Map<String, dynamic>> upgradeRepositoryLayoutProgress() async {
    final result = await FFIBridge.upgradeRepositoryLayoutProgress();
    return _resultDataMap(result);
  }

  @override
  Future<void> repairIndex(
    String backupId, {
    bool readAllPacks = false,
    bool confirm = false,
  }) async {
    return _onOwnConnection(() async {
      final result = await FFIBridge.repairRepositoryIndex(
        backupId: backupId,
        readAllPacks: readAllPacks,
        confirm: confirm,
      );
      _require(result, 'repairIndex');
    });
  }

  @override
  Future<int> unlockRepository(
    String backupId, {
    bool removeAll = false,
    bool confirm = false,
  }) async {
    return _onOwnConnection(() async {
      final result = await FFIBridge.unlockRepository(
        backupId: backupId,
        removeAll: removeAll,
        confirm: confirm,
      );
      _require(result, 'unlockRepository');
      final data = _resultDataMap(result);
      final removed = data['removed'];
      return removed is num ? removed.toInt() : int.tryParse('$removed') ?? 0;
    });
  }

  @override
  Future<void> cancelCopy() async {
    final result = await FFIBridge.cancelCopy();
    _require(result, 'cancelCopy');
  }

  @override
  Future<Map<String, dynamic>> rclonePublicShareLink({
    required String remote,
    required String path,
    required String localPath,
    int expireSeconds = 604800,
  }) async {
    final result = await FFIBridge.rclonePublicShareLink(
      remote: remote,
      path: path,
      localPath: localPath,
      expireSeconds: expireSeconds,
    );
    _require(result, 'rclonePublicShareLink');
    return _resultDataMap(result);
  }

  @override
  Future<Map<String, dynamic>> startWebDav(String password) async {
    return _onOwnConnection(() async {
      final result = await FFIBridge.startWebDav(password);
      _require(result, 'startWebDav');
      return _resultDataMap(result);
    });
  }

  @override
  Future<void> stopWebDav() async {
    final result = await FFIBridge.stopWebDav();
    _require(result, 'stopWebDav');
  }

  @override
  Future<Map<String, dynamic>> repairSnapshots({
    required String backupId,
    List<String> snapshotIds = const [],
    bool dryRun = true,
    bool forget = false,
    bool confirm = false,
  }) async {
    return _onOwnConnection(() async {
      final result = await FFIBridge.repairSnapshots(
        backupId: backupId,
        snapshotIds: snapshotIds,
        dryRun: dryRun,
        forget: forget,
        confirm: confirm,
      );
      _require(result, 'repairSnapshots');
      return _resultDataMap(result);
    });
  }

  @override
  Future<Map<String, dynamic>> copyProgress() async {
    final result = await FFIBridge.copyProgress();
    _require(result, 'copyProgress');
    return _resultDataMap(result);
  }

  @override
  Future<Map<String, dynamic>> copySnapshots(
    SnapshotCopyRequest request,
  ) async {
    Future<Map<String, dynamic>> copy() async {
      final result = await FFIBridge.copySnapshots(
        sourceRemote: request.sourceRemote,
        sourcePath: request.sourcePath,
        sourceBackupId: request.sourceBackupId,
        destinationRemote: request.destinationRemote,
        destinationPath: request.destinationPath,
        destinationBackupId: request.destinationBackupId,
        snapshotIds: request.snapshotIds,
        host: request.host,
        path: request.path,
        tags: request.tags,
      );
      _require(result, 'copySnapshots');
      return _resultDataMap(result);
    }

    // The request names both repositories, so a copy, which can take hours,
    // does not hold the shared connection. The Wasm build has only that one.
    return kIsWeb ? _onRepository(copy) : copy();
  }

  @override
  Future<List<RepositoryKeyInfo>> listKeys(String backupId) async {
    return _onOwnConnection(() async {
      final result = await FFIBridge.listRepositoryKeys(backupId);
      _require(result, 'listKeys');
      final data = _resultDataMap(result);
      final raw = data['keys'];
      if (raw is! List) return const [];
      return raw
          .whereType<Map>()
          .map(
            (entry) =>
                RepositoryKeyInfo.fromMap(Map<String, dynamic>.from(entry)),
          )
          .toList(growable: false);
    });
  }

  @override
  Future<String> addKey({
    required String backupId,
    required String newPassword,
    String username = '',
    String hostname = '',
  }) async {
    return _onOwnConnection(() async {
      final result = await FFIBridge.addRepositoryKey(
        backupId: backupId,
        newPassword: newPassword,
        username: username,
        hostname: hostname,
      );
      _require(result, 'addKey');
      return (_resultDataMap(result)['id'] ?? '').toString();
    });
  }

  @override
  Future<void> removeKey({required String backupId, required String id}) async {
    return _onOwnConnection(() async {
      final result = await FFIBridge.removeRepositoryKey(
        backupId: backupId,
        id: id,
      );
      _require(result, 'removeKey');
    });
  }

  @override
  Future<void> prune(
    String backupId,
    String unusedPercent, {
    bool dryRun = false,
    bool repackCacheableOnly = false,
    bool repackUncompressed = false,
    int maxRepackBytes = 0,
    int smallPackBytes = 0,
  }) async {
    return _onOwnConnection(() async {
      final result = await FFIBridge.pruneAdvanced(
        backupId: backupId,
        unusedPercent: unusedPercent,
        dryRun: dryRun,
        repackCacheableOnly: repackCacheableOnly,
        repackUncompressed: repackUncompressed,
        maxRepackBytes: maxRepackBytes,
        smallPackBytes: smallPackBytes,
      );
      _require(result, 'prune');
    });
  }

  @override
  Future<void> disconnect() async {
    // Only when this repository is the connected one: another screen may
    // have connected its own since.
    await _nativeConnection.exclusive(() async {
      if (!_nativeConnection.isCurrent(_key)) return _nativeConnection.current;
      final result = await FFIBridge.disconnect();
      _require(result, 'disconnect');
      return null;
    });
  }

  @override
  Future<DirectoryEntriesResult> listDir(
    String snapshotID,
    String browseDir,
    String backupId,
  ) async {
    return _onRepository(() async {
      final stopwatch = Stopwatch()..start();
      final result = await FFIBridge.listDir(snapshotID, browseDir, backupId);
      _require(result, 'listDir');
      final directoryEntries = _directoryEntriesResultFromData(result['data']);
      _repoLog(
        'listDir snapshot=$snapshotID dir=$browseDir elapsed=${stopwatch.elapsedMilliseconds}ms treeId=${directoryEntries.treeId ?? ''}',
      );
      return directoryEntries;
    });
  }

  @override
  Future<String> extractFile(
    String snapshotID,
    String filePath,
    String backupId,
  ) async {
    return _onRepository(() async {
      final result = await FFIBridge.extractFile(
        snapshotID,
        filePath,
        backupId,
      );
      _require(result, 'extractFile');
      return _resultDataMap(result)['local_path'] as String;
    });
  }

  @override
  Future<Map<String, dynamic>> diffSnapshots({
    required String snapshotId1,
    required String snapshotId2,
    required String backupId,
  }) async {
    return _onOwnConnection(() async {
      final result = await FFIBridge.diffSnapshots(
        snapshotId1: snapshotId1,
        snapshotId2: snapshotId2,
        backupId: backupId,
      );
      _require(result, 'diffSnapshots');
      return _resultDataMap(result);
    });
  }

  @override
  Future<List<String>> forgetSnapshots({
    required List<String> snapshotIds,
    required String backupId,
  }) async {
    return _onOwnConnection(() async {
      final result = await FFIBridge.forgetSnapshots(
        snapshotIds: snapshotIds,
        backupId: backupId,
      );
      _require(result, 'forgetSnapshots');
      return List<String>.from(_resultDataMap(result)['forgotten'] ?? const []);
    });
  }

  @override
  Future<Map<String, dynamic>> forgetByPolicy({
    required String backupId,
    required Map<String, dynamic> policy,
    Map<String, bool>? groupBy,
    bool dryRun = false,
  }) async {
    return _onOwnConnection(() async {
      final result = await FFIBridge.forgetByPolicy(
        backupId: backupId,
        policy: policy,
        groupBy: groupBy,
        dryRun: dryRun,
      );
      _require(result, 'forgetByPolicy');
      return _resultDataMap(result);
    });
  }

  @override
  Future<Map<String, dynamic>> rewriteSnapshot({
    required String snapshotId,
    required List<String> excludePaths,
    required String backupId,
  }) async {
    return _onOwnConnection(() async {
      final result = await FFIBridge.rewriteSnapshot(
        snapshotId: snapshotId,
        excludePaths: excludePaths,
        backupId: backupId,
      );
      _require(result, 'rewriteSnapshot');
      return _resultDataMap(result);
    });
  }

  @override
  Future<String> extractFileWithProgress({
    required String snapshotId,
    required String filePath,
    required String backupId,
    String? parentTreeId,
  }) async {
    return _onOwnConnection(() async {
      final result = await FFIBridge.extractFileWithProgress(
        snapshotId: snapshotId,
        filePath: filePath,
        backupId: backupId,
        parentTreeId: parentTreeId,
      );
      _require(result, 'extractFileWithProgress');
      return _resultDataMap(result)['local_path'] as String;
    });
  }

  @override
  Future<Map<String, dynamic>> getExtractProgress() async {
    final result = await FFIBridge.getExtractProgress();
    _require(result, 'getExtractProgress');
    return _resultDataMap(result);
  }

  @override
  Future<Map<String, dynamic>> extractSelection({
    required String snapshotId,
    required List<String> paths,
    required String backupId,
    String? destPath,
  }) async {
    return _onOwnConnection(() async {
      final result = await FFIBridge.extractSelection(
        snapshotId: snapshotId,
        paths: paths,
        backupId: backupId,
        destPath: destPath,
      );
      _require(result, 'extractSelection');
      return _resultDataMap(result);
    });
  }

  @override
  Future<Map<String, dynamic>> extractSnapshotArchive({
    required String snapshotId,
    required String backupId,
  }) async {
    return _onRepository(() async {
      if (!AppRuntime.isWeb) {
        throw const FfiException(
          'Browser snapshot archive downloads are only available in the web build.',
          code: 'UNSUPPORTED_PLATFORM',
        );
      }

      final result = await FFIBridge.extractSnapshotArchive(
        snapshotId: snapshotId,
        backupId: backupId,
      );
      _require(result, 'extractSnapshotArchive');
      return _resultDataMap(result);
    });
  }

  @override
  Future<Map<String, dynamic>> restoreSnapshotToDirectory({
    required String snapshotId,
    required String backupId,
    required String directoryHandleToken,
    String? destPath,
  }) async {
    return _onRepository(() async {
      if (!AppRuntime.isStandaloneWeb) {
        throw const FfiException(
          'Direct browser folder restores are only available in the standalone web build.',
          code: 'UNSUPPORTED_PLATFORM',
        );
      }
      if (!AppRuntime.supportsFileSystemAccessAPI) {
        throw const FfiException(
          'This browser does not support direct folder restore. Use ZIP download instead.',
          code: 'UNSUPPORTED_PLATFORM',
        );
      }

      final result = await FFIBridge.restoreSnapshotToDirectory(
        snapshotId: snapshotId,
        backupId: backupId,
        directoryHandleToken: directoryHandleToken,
        destPath: destPath,
      );
      _require(result, 'restoreSnapshotToDirectory');
      return _resultDataMap(result);
    });
  }

  @override
  Future<Map<String, dynamic>> exportSnapshotArchive({
    required String snapshotId,
    required String backupId,
    required String outputPath,
  }) async {
    return _onOwnConnection(() async {
      if (!AppRuntime.isNative) {
        throw const FfiException(
          'Snapshot ZIP export is only available in the native app.',
          code: 'UNSUPPORTED_PLATFORM',
        );
      }

      final result = await FFIBridge.exportSnapshotArchive(
        snapshotId: snapshotId,
        backupId: backupId,
        outputPath: outputPath,
      );
      _require(result, 'exportSnapshotArchive');
      return _resultDataMap(result);
    });
  }

  @override
  Future<Map<String, dynamic>> getRepoStats(String backupId) async {
    return _onOwnConnection(() async {
      final result = await FFIBridge.getRepoStats(backupId);
      _require(result, 'getRepoStats');
      return _resultDataMap(result);
    });
  }
}

final class _EmbeddedLocalRepositoryTransport extends _RepositoryTransport {
  _EmbeddedLocalRepositoryTransport(
    this._syncClientService, {
    required this.remote,
    required this.path,
    required bool Function(String remote, String path) isConnectedTo,
  }) : _isConnectedTo = isConnectedTo;

  final bool Function(String remote, String path) _isConnectedTo;

  final SyncClientService _syncClientService;

  @override
  final String remote;

  @override
  final String path;

  Future<Map<String, dynamic>> _invoke(
    String operation, {
    Map<String, dynamic>? payload,
  }) {
    return _syncClientService.invokeEmbeddedLocalRepositoryOperation(
      operation,
      payload: payload,
    );
  }

  Map<String, dynamic> _payloadWithPath(Map<String, dynamic> payload) {
    return {'path': path, ...payload};
  }

  @override
  Future<void> connect({String? serializedRemoteConfig}) async {
    final stopwatch = Stopwatch()..start();
    if (_isConnectedTo(remote, path)) {
      _repoLog(
        'embedded-local connect reuse path=$path elapsed=${stopwatch.elapsedMilliseconds}ms',
      );
      return;
    }
    final result = await _invoke(
      'connect',
      payload: {'remoteName': remote, 'path': path},
    );
    _require(result, 'connect');
    _repoLog(
      'embedded-local connect path=$path elapsed=${stopwatch.elapsedMilliseconds}ms',
    );
  }

  @override
  Future<void> initRepository(String backupId) async {
    final result = await _invoke(
      'initRepository',
      payload: {'remote': remote, 'path': path, 'backupId': backupId},
    );
    _require(result, 'initRepository');
  }

  @override
  Future<List<String>> listSnapshots() async {
    final stopwatch = Stopwatch()..start();
    final result = await _invoke(
      'listSnapshots',
      payload: _payloadWithPath(const {}),
    );
    _require(result, 'listSnapshots');
    final data = List<String>.from(result['data'] as List? ?? const []);
    _repoLog(
      'embedded-local listSnapshots count=${data.length} elapsed=${stopwatch.elapsedMilliseconds}ms',
    );
    return data;
  }

  @override
  Future<void> prepareRepository(String backupId) async {
    final stopwatch = Stopwatch()..start();
    final result = await _invoke(
      'prepareRepository',
      payload: _payloadWithPath({'backupId': backupId}),
    );
    _require(result, 'prepareRepository');
    _repoLog(
      'embedded-local prepareRepository elapsed=${stopwatch.elapsedMilliseconds}ms',
    );
  }

  @override
  Future<List<Map<String, dynamic>>> getSnapshotSummariesBatch(
    List<String> snapshotIDs,
    String backupId,
  ) async {
    final stopwatch = Stopwatch()..start();
    final resultMap = await _invoke(
      'getSnapshotSummariesBatch',
      payload: _payloadWithPath({
        'snapshotIDs': snapshotIDs,
        'backupId': backupId,
      }),
    );
    _require(resultMap, 'getSnapshotSummariesBatch');
    final result = List<Map<String, dynamic>>.from(
      (resultMap['data'] as List? ?? const []).map(
        (entry) => Map<String, dynamic>.from(entry as Map),
      ),
    );
    _repoLog(
      'embedded-local getSnapshotSummariesBatch count=${result.length} elapsed=${stopwatch.elapsedMilliseconds}ms',
    );
    return result;
  }

  @override
  Future<Map<String, dynamic>> getSnapshot(
    String snapshotID,
    String backupId,
  ) async {
    final stopwatch = Stopwatch()..start();
    final result = await _invoke(
      'getSnapshot',
      payload: _payloadWithPath({
        'snapshotID': snapshotID,
        'backupId': backupId,
      }),
    );
    _require(result, 'getSnapshot');
    _repoLog(
      'embedded-local getSnapshot id=$snapshotID elapsed=${stopwatch.elapsedMilliseconds}ms',
    );
    return Map<String, dynamic>.from(result);
  }

  @override
  Future<BackupResult> backup(BackupRequest request) async {
    final result = await _invoke(
      'backup',
      payload: _payloadWithPath(request.toMap()),
    );
    _require(result, 'backup', allowSkippedSourceData: true);
    return BackupResult.fromData(_resultDataMap(result));
  }

  @override
  Future<BackupProgress> getBackupProgress() async {
    final result = await _invoke('getBackupProgress');
    _require(result, 'getBackupProgress');
    return BackupProgress.fromMap(_resultDataMap(result));
  }

  @override
  Future<bool> cancelBackup() => cancelOperation(EngineOperation.backup);

  @override
  Future<bool> cancelOperation(String kind) async =>
      (await _invoke('cancelOperation', payload: {'kind': kind}))['success'] ==
      true;

  @override
  Future<Map<String, dynamic>> restore(
    String snapshotID,
    String dest,
    String backupId, {
    String overwrite = 'if-changed',
    bool dryRun = false,
    bool delete = false,
    bool confirmDelete = false,
    bool sparse = false,
    List<String> includePaths = const [],
    String resumeFile = '',
  }) async {
    if (overwrite != 'if-changed' ||
        dryRun ||
        delete ||
        confirmDelete ||
        sparse ||
        includePaths.isNotEmpty) {
      throw const FfiException(
        'Advanced restore options are not available for embedded local repositories.',
        code: 'UNSUPPORTED_PLATFORM',
      );
    }
    final result = await _invoke(
      'restore',
      payload: _payloadWithPath({
        'snapshotID': snapshotID,
        'dest': dest,
        'backupId': backupId,
      }),
    );
    _require(result, 'restore');
    return _resultDataMap(result);
  }

  @override
  Future<Map<String, dynamic>> check(
    String backupId, {
    bool readData = false,
  }) async {
    if (readData) {
      throw const FfiException(
        'Deep repository checks are not available for embedded local repositories.',
        code: 'UNSUPPORTED_PLATFORM',
      );
    }
    final result = await _invoke(
      'check',
      payload: _payloadWithPath({'backupId': backupId}),
    );
    _require(result, 'check');
    return _resultDataMap(result);
  }

  @override
  Future<Map<String, dynamic>> repositoryLayout() async {
    final result = await _invoke(
      'repositoryLayout',
      payload: _payloadWithPath({}),
    );
    _require(result, 'repositoryLayout');
    return _resultDataMap(result);
  }

  @override
  Future<Map<String, dynamic>> upgradeRepositoryLayout(String backupId) async {
    final result = await _invoke(
      'upgradeRepositoryLayout',
      payload: _payloadWithPath({'backupId': backupId, 'confirm': true}),
    );
    _require(result, 'upgradeRepositoryLayout');
    return _resultDataMap(result);
  }

  @override
  Future<Map<String, dynamic>> upgradeRepositoryLayoutProgress() async {
    return const {'active': false, 'total': 0, 'moved': 0};
  }

  @override
  Future<void> repairIndex(
    String backupId, {
    bool readAllPacks = false,
    bool confirm = false,
  }) async {
    throw const FfiException(
      'Index repair is not available for embedded local repositories.',
      code: 'UNSUPPORTED_PLATFORM',
    );
  }

  @override
  Future<int> unlockRepository(
    String backupId, {
    bool removeAll = false,
    bool confirm = false,
  }) async {
    throw const FfiException(
      'Repository unlock is not available for embedded local repositories.',
      code: 'UNSUPPORTED_PLATFORM',
    );
  }

  @override
  Future<void> cancelCopy() async {
    throw const FfiException(
      'Snapshot copy is not available for embedded local repositories.',
      code: 'UNSUPPORTED_PLATFORM',
    );
  }

  @override
  Future<Map<String, dynamic>> rclonePublicShareLink({
    required String remote,
    required String path,
    required String localPath,
    int expireSeconds = 604800,
  }) async {
    throw const FfiException(
      'rclone public links are not available for embedded local repositories.',
      code: 'UNSUPPORTED_PLATFORM',
    );
  }

  @override
  Future<Map<String, dynamic>> startWebDav(String password) async {
    throw const FfiException(
      'WebDAV browsing is not available for embedded local repositories.',
      code: 'UNSUPPORTED_PLATFORM',
    );
  }

  @override
  Future<void> stopWebDav() async {
    throw const FfiException(
      'WebDAV browsing is not available for embedded local repositories.',
      code: 'UNSUPPORTED_PLATFORM',
    );
  }

  @override
  Future<Map<String, dynamic>> repairSnapshots({
    required String backupId,
    List<String> snapshotIds = const [],
    bool dryRun = true,
    bool forget = false,
    bool confirm = false,
  }) async {
    throw const FfiException(
      'Snapshot repair is not available for embedded local repositories.',
      code: 'UNSUPPORTED_PLATFORM',
    );
  }

  @override
  Future<Map<String, dynamic>> copyProgress() async {
    throw const FfiException(
      'Snapshot copy is not available for embedded local repositories.',
      code: 'UNSUPPORTED_PLATFORM',
    );
  }

  @override
  Future<Map<String, dynamic>> copySnapshots(
    SnapshotCopyRequest request,
  ) async {
    throw const FfiException(
      'Snapshot copy is not available for embedded local repositories.',
      code: 'UNSUPPORTED_PLATFORM',
    );
  }

  @override
  Future<List<RepositoryKeyInfo>> listKeys(String backupId) async {
    throw const FfiException(
      'Repository keys are not available for embedded local repositories.',
      code: 'UNSUPPORTED_PLATFORM',
    );
  }

  @override
  Future<String> addKey({
    required String backupId,
    required String newPassword,
    String username = '',
    String hostname = '',
  }) async {
    throw const FfiException(
      'Repository keys are not available for embedded local repositories.',
      code: 'UNSUPPORTED_PLATFORM',
    );
  }

  @override
  Future<void> removeKey({required String backupId, required String id}) async {
    throw const FfiException(
      'Repository keys are not available for embedded local repositories.',
      code: 'UNSUPPORTED_PLATFORM',
    );
  }

  @override
  Future<void> prune(
    String backupId,
    String unusedPercent, {
    bool dryRun = false,
    bool repackCacheableOnly = false,
    bool repackUncompressed = false,
    int maxRepackBytes = 0,
    int smallPackBytes = 0,
  }) async {
    if (dryRun ||
        repackCacheableOnly ||
        repackUncompressed ||
        maxRepackBytes != 0 ||
        smallPackBytes != 0) {
      throw const FfiException(
        'Advanced prune options are not available for embedded local repositories.',
        code: 'UNSUPPORTED_PLATFORM',
      );
    }
    final result = await _invoke(
      'prune',
      payload: _payloadWithPath({
        'backupId': backupId,
        'unusedPercent': unusedPercent,
      }),
    );
    _require(result, 'prune');
  }

  @override
  Future<void> disconnect() async {
    final result = await _invoke('disconnect');
    _require(result, 'disconnect');
  }

  @override
  Future<DirectoryEntriesResult> listDir(
    String snapshotID,
    String browseDir,
    String backupId,
  ) async {
    final stopwatch = Stopwatch()..start();
    final result = await _invoke(
      'listDir',
      payload: _payloadWithPath({
        'snapshotID': snapshotID,
        'browseDir': browseDir,
        'backupId': backupId,
      }),
    );
    _require(result, 'listDir');
    final directoryEntries = _directoryEntriesResultFromData(result['data']);
    _repoLog(
      'embedded-local listDir snapshot=$snapshotID dir=$browseDir elapsed=${stopwatch.elapsedMilliseconds}ms treeId=${directoryEntries.treeId ?? ''}',
    );
    return directoryEntries;
  }

  @override
  Future<String> extractFile(
    String snapshotID,
    String filePath,
    String backupId,
  ) async {
    final result = await _invoke(
      'extractFile',
      payload: _payloadWithPath({
        'snapshotID': snapshotID,
        'filePath': filePath,
        'backupId': backupId,
      }),
    );
    _require(result, 'extractFile');
    return _resultDataMap(result)['local_path'] as String;
  }

  @override
  Future<Map<String, dynamic>> diffSnapshots({
    required String snapshotId1,
    required String snapshotId2,
    required String backupId,
  }) async {
    final result = await _invoke(
      'diffSnapshots',
      payload: _payloadWithPath({
        'snapshotId1': snapshotId1,
        'snapshotId2': snapshotId2,
        'backupId': backupId,
      }),
    );
    _require(result, 'diffSnapshots');
    return _resultDataMap(result);
  }

  @override
  Future<List<String>> forgetSnapshots({
    required List<String> snapshotIds,
    required String backupId,
  }) async {
    final result = await _invoke(
      'forgetSnapshots',
      payload: _payloadWithPath({
        'snapshotIds': snapshotIds,
        'backupId': backupId,
      }),
    );
    _require(result, 'forgetSnapshots');
    return List<String>.from(_resultDataMap(result)['forgotten'] ?? const []);
  }

  @override
  Future<Map<String, dynamic>> forgetByPolicy({
    required String backupId,
    required Map<String, dynamic> policy,
    Map<String, bool>? groupBy,
    bool dryRun = false,
  }) async {
    final result = await _invoke(
      'forgetByPolicy',
      payload: _payloadWithPath({
        'backupId': backupId,
        'policy': policy,
        if (groupBy != null) 'groupBy': groupBy,
        'dryRun': dryRun,
      }),
    );
    _require(result, 'forgetByPolicy');
    return _resultDataMap(result);
  }

  @override
  Future<Map<String, dynamic>> rewriteSnapshot({
    required String snapshotId,
    required List<String> excludePaths,
    required String backupId,
  }) async {
    final result = await _invoke(
      'rewriteSnapshot',
      payload: _payloadWithPath({
        'snapshotId': snapshotId,
        'excludePaths': excludePaths,
        'backupId': backupId,
      }),
    );
    _require(result, 'rewriteSnapshot');
    return _resultDataMap(result);
  }

  @override
  Future<String> extractFileWithProgress({
    required String snapshotId,
    required String filePath,
    required String backupId,
    String? parentTreeId,
  }) async {
    final result = await _invoke(
      'extractFileWithProgress',
      payload: _payloadWithPath({
        'snapshotID': snapshotId,
        'filePath': filePath,
        'backupId': backupId,
        if (parentTreeId != null) 'parentTreeId': parentTreeId,
      }),
    );
    _require(result, 'extractFileWithProgress');
    return _resultDataMap(result)['local_path'] as String;
  }

  @override
  Future<Map<String, dynamic>> getExtractProgress() async {
    final result = await _invoke('getExtractProgress');
    _require(result, 'getExtractProgress');
    return _resultDataMap(result);
  }

  @override
  Future<Map<String, dynamic>> extractSelection({
    required String snapshotId,
    required List<String> paths,
    required String backupId,
    String? destPath,
  }) async {
    final result = await _invoke(
      'extractSelection',
      payload: _payloadWithPath({
        'snapshotID': snapshotId,
        'paths': paths,
        'backupId': backupId,
        if (destPath != null) 'destPath': destPath,
      }),
    );
    _require(result, 'extractSelection');
    return _resultDataMap(result);
  }

  @override
  Future<Map<String, dynamic>> extractSnapshotArchive({
    required String snapshotId,
    required String backupId,
  }) {
    throw const FfiException(
      'Browser snapshot archive downloads are not available for embedded local repositories.',
      code: 'UNSUPPORTED_PLATFORM',
    );
  }

  @override
  Future<Map<String, dynamic>> restoreSnapshotToDirectory({
    required String snapshotId,
    required String backupId,
    required String directoryHandleToken,
    String? destPath,
  }) {
    throw const FfiException(
      'Direct browser folder restores are not available for embedded local repositories.',
      code: 'UNSUPPORTED_PLATFORM',
    );
  }

  @override
  Future<Map<String, dynamic>> exportSnapshotArchive({
    required String snapshotId,
    required String backupId,
    required String outputPath,
  }) {
    throw const FfiException(
      'Native snapshot ZIP export is not available for embedded local repositories.',
      code: 'UNSUPPORTED_PLATFORM',
    );
  }

  @override
  Future<Map<String, dynamic>> getRepoStats(String backupId) async {
    final result = await _invoke(
      'getRepoStats',
      payload: _payloadWithPath({'backupId': backupId}),
    );
    _require(result, 'getRepoStats');
    return _resultDataMap(result);
  }
}
