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

final class _BridgeRemoteConfigState {
  final Map<String, String> registeredRemoteConfigs = {};
  final Map<String, String> effectiveRemoteConfigs = {};
}

final class _BridgeRemoteConfigCoordinator {
  _BridgeRemoteConfigCoordinator(
    this._oauthService,
    this._repositoryConfigService,
    this._state,
  );

  final OAuthService _oauthService;
  final RepositoryConfigService _repositoryConfigService;
  final _BridgeRemoteConfigState _state;

  String? cachedConfigFor(String remote) {
    return _state.effectiveRemoteConfigs[remote.trim()];
  }

  Future<String?> prepareForConnect({
    required String remote,
    required String path,
    required String? serializedRemoteConfig,
    required bool forceRefresh,
  }) async {
    final effectiveConfig = await _refreshRemoteConfigIfNeeded(
      remote: remote,
      path: path,
      serializedRemoteConfig: serializedRemoteConfig,
      forceRefresh: forceRefresh,
    );
    // The bridge keeps remote registration as process-local side effects, so a
    // refreshed or restored config must be replayed before the next connect.
    await _restoreRemoteConfigIfNeeded(remote, effectiveConfig);
    return effectiveConfig;
  }

  Future<String?> _refreshRemoteConfigIfNeeded({
    required String remote,
    required String path,
    required String? serializedRemoteConfig,
    required bool forceRefresh,
  }) async {
    final raw = serializedRemoteConfig?.trim();
    if (raw == null || raw.isEmpty) {
      return raw;
    }

    final config = _decodeSerializedRemoteConfig(raw);
    if (config == null) {
      return raw;
    }

    final shouldRefresh = forceRefresh
        ? _oauthService.canSilentlyRefreshRcloneConfig(config)
        : _oauthService.shouldRefreshRcloneConfig(config);
    if (!shouldRefresh) {
      _state.effectiveRemoteConfigs[remote] = raw;
      return raw;
    }

    try {
      final refreshedConfig = await _oauthService.refreshRcloneConfig(config);
      final refreshedRaw = jsonEncode(refreshedConfig);
      _state.effectiveRemoteConfigs[remote] = refreshedRaw;
      await _persistRefreshedRemoteConfig(
        remote: remote,
        path: path,
        serializedRemoteConfig: refreshedRaw,
      );
      _repoLog(
        'silent refresh applied remote=$remote force=$forceRefresh keys=${refreshedConfig.length}',
      );
      return refreshedRaw;
    } on OAuthRefreshException catch (error) {
      _repoLog(
        'silent refresh unavailable remote=$remote force=$forceRefresh requires_ui=${error.userInteractionRequired} error=$error',
      );
      if (forceRefresh) {
        throw const FfiException(
          'Cloud authentication expired. Reconnect the cloud account and try again.',
          code: 'REMOTE_AUTH_EXPIRED',
        );
      }
      return raw;
    } catch (error) {
      _repoLog(
        'silent refresh failed remote=$remote force=$forceRefresh error=$error',
      );
      if (forceRefresh) {
        throw const FfiException(
          'Cloud authentication expired. Reconnect the cloud account and try again.',
          code: 'REMOTE_AUTH_EXPIRED',
        );
      }
      return raw;
    }
  }

  Future<void> _persistRefreshedRemoteConfig({
    required String remote,
    required String path,
    required String serializedRemoteConfig,
  }) async {
    final updated = await _repositoryConfigService
        .updateRcloneConfigForLocation(
          remoteName: remote,
          path: path,
          rcloneConfig: serializedRemoteConfig,
        );
    _repoLog(
      'persist refreshed config remote=$remote path=$path updated=$updated',
    );
  }

  Map<String, String>? _decodeSerializedRemoteConfig(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) {
      return null;
    }

    final config = <String, String>{};
    for (final entry in decoded.entries) {
      final value = entry.value;
      if (value == null) {
        continue;
      }
      config[entry.key] = value.toString();
    }
    return config.isEmpty ? null : config;
  }

  Future<void> _restoreRemoteConfigIfNeeded(
    String remote,
    String? serializedRemoteConfig,
  ) async {
    if (remote.isEmpty || remote == 'local') {
      return;
    }

    final raw = serializedRemoteConfig?.trim();
    if (raw == null || raw.isEmpty) {
      return;
    }

    _state.effectiveRemoteConfigs[remote] = raw;

    if (_state.registeredRemoteConfigs[remote] == raw) {
      _repoLog('registerRemote unchanged remote=$remote');
      return;
    }

    final config = _decodeSerializedRemoteConfig(raw);
    if (config == null) {
      throw const FfiException(
        'Stored rclone config is invalid',
        code: 'INVALID_RCLONE_CONFIG',
      );
    }

    await FFIBridge.registerRemote(remote, config);
    _state.registeredRemoteConfigs[remote] = raw;
    _repoLog('registerRemote restored remote=$remote keys=${config.length}');
  }
}

abstract class _RepositoryTransport {
  String get remote;
  String get path;

  bool matches(String otherRemote, String otherPath) {
    return remote == otherRemote.trim() && path == otherPath.trim();
  }

  Future<void> connect({String? serializedRemoteConfig});

  Future<void> initRepository(String password);

  Future<List<String>> listSnapshots();

  Future<void> prepareRepository(String password);

  Future<List<Map<String, dynamic>>> getSnapshotSummariesBatch(
    List<String> snapshotIDs,
    String password,
  );

  Future<Map<String, dynamic>> getSnapshot(String snapshotID, String password);

  Future<Map<String, dynamic>> backup(BackupRequest request);

  Future<BackupProgress> getBackupProgress();

  /// Whether a running backup was told to stop.
  Future<bool> cancelBackup();

  /// Whether running operations of [kind] (an [EngineOperation]) were told
  /// to stop.
  Future<bool> cancelOperation(String kind);

  Future<Map<String, dynamic>> restore(
    String snapshotID,
    String dest,
    String password, {
    String overwrite = 'if-changed',
    bool dryRun = false,
    bool delete = false,
    bool confirmDelete = false,
    bool sparse = false,
  });

  Future<Map<String, dynamic>> check(String password, {bool readData = false});

  Future<void> repairIndex(
    String password, {
    bool readAllPacks = false,
    bool confirm = false,
  });

  /// `{layout: standard|legacy, upgrade_available: bool}`.
  Future<Map<String, dynamic>> repositoryLayout();

  /// Moves a legacy Syncter repository to the standard restic layout.
  Future<Map<String, dynamic>> upgradeRepositoryLayout(String password);

  /// `{active, total, moved}` while [upgradeRepositoryLayout] runs.
  Future<Map<String, dynamic>> upgradeRepositoryLayoutProgress();

  Future<int> unlockRepository(
    String password, {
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
    required String password,
    List<String> snapshotIds,
    bool dryRun,
    bool forget,
    bool confirm,
  });

  Future<Map<String, dynamic>> copyProgress();

  Future<void> cancelCopy();

  Future<Map<String, dynamic>> copySnapshots(SnapshotCopyRequest request);

  Future<List<RepositoryKeyInfo>> listKeys(String password);

  Future<String> addKey({
    required String password,
    required String newPassword,
    String username,
    String hostname,
  });

  Future<void> removeKey({required String password, required String id});

  Future<void> prune(
    String password,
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
    String password,
  );

  Future<String> extractFile(
    String snapshotID,
    String filePath,
    String password,
  );

  Future<Map<String, dynamic>> diffSnapshots({
    required String snapshotId1,
    required String snapshotId2,
    required String password,
  });

  Future<List<String>> forgetSnapshots({
    required List<String> snapshotIds,
    required String password,
  });

  Future<Map<String, dynamic>> forgetByPolicy({
    required String password,
    required Map<String, dynamic> policy,
    Map<String, bool>? groupBy,
    bool dryRun = false,
  });

  Future<Map<String, dynamic>> rewriteSnapshot({
    required String snapshotId,
    required List<String> excludePaths,
    required String password,
  });

  Future<String> extractFileWithProgress({
    required String snapshotId,
    required String filePath,
    required String password,
    String? parentTreeId,
  });

  Future<Map<String, dynamic>> getExtractProgress();

  Future<Map<String, dynamic>> extractSelection({
    required String snapshotId,
    required List<String> paths,
    required String password,
    String? destPath,
  });

  Future<Map<String, dynamic>> extractSnapshotArchive({
    required String snapshotId,
    required String password,
  });

  Future<Map<String, dynamic>> restoreSnapshotToDirectory({
    required String snapshotId,
    required String password,
    required String directoryHandleToken,
    String? destPath,
  });

  Future<Map<String, dynamic>> exportSnapshotArchive({
    required String snapshotId,
    required String password,
    required String outputPath,
  });

  Future<Map<String, dynamic>> getRepoStats(String password);
}

/// The native side's one connected repository (Go keeps a single current
/// connection for the whole app); see [ConnectionLock].
final _nativeConnection = ConnectionLock();

final class _BridgeRepositoryTransport extends _RepositoryTransport {
  _BridgeRepositoryTransport({
    required this.remote,
    required this.path,
    required _BridgeRemoteConfigCoordinator remoteConfigCoordinator,
    required bool Function(String remote, String path) isConnectedTo,
  }) : _remoteConfigCoordinator = remoteConfigCoordinator,
       _isConnectedTo = isConnectedTo;

  @override
  final String remote;

  @override
  final String path;

  final _BridgeRemoteConfigCoordinator _remoteConfigCoordinator;
  final bool Function(String remote, String path) _isConnectedTo;

  @override
  Future<void> connect({String? serializedRemoteConfig}) async {
    final stopwatch = Stopwatch()..start();
    var effectiveConfig =
        _remoteConfigCoordinator.cachedConfigFor(remote) ??
        serializedRemoteConfig?.trim();

    effectiveConfig = await _remoteConfigCoordinator.prepareForConnect(
      remote: remote,
      path: path,
      serializedRemoteConfig: effectiveConfig,
      forceRefresh: false,
    );

    if (_isConnectedTo(remote, path) && _nativeConnection.isCurrent(_key)) {
      _repoLog(
        'connect reuse remote=$remote path=$path elapsed=${stopwatch.elapsedMilliseconds}ms',
      );
      return;
    }

    _effectiveConfig = effectiveConfig;
    await _nativeConnection.use(_key, _connectNatively, () async {});

    _repoLog(
      'connect remote=$remote path=$path elapsed=${stopwatch.elapsedMilliseconds}ms',
    );
  }

  String get _key => ConnectionLock.keyFor(remote, path);
  String? _effectiveConfig;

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

  /// Connects the native side to this repository, refreshing an expired
  /// cloud sign-in once. Only [_nativeConnection] calls it.
  Future<void> _connectNatively() async {
    final effectiveConfig = _effectiveConfig;
    try {
      final result = await FFIBridge.connect(remote, path);
      _require(result, 'connect');
    } on FfiException catch (error) {
      if (!error.isRemoteAuthExpired ||
          effectiveConfig == null ||
          effectiveConfig.isEmpty) {
        rethrow;
      }

      final refreshedConfig = await _remoteConfigCoordinator.prepareForConnect(
        remote: remote,
        path: path,
        serializedRemoteConfig: effectiveConfig,
        forceRefresh: true,
      );

      if (refreshedConfig == null || refreshedConfig == effectiveConfig) {
        rethrow;
      }

      _effectiveConfig = refreshedConfig;
      final retry = await FFIBridge.connect(remote, path);
      _require(retry, 'connect');
    }
  }

  @override
  Future<void> initRepository(String password) async {
    // Creating a repository also connects the native side to it.
    await _nativeConnection.exclusive(() async {
      final result = await FFIBridge.initRepository(remote, path, password);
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
  Future<void> prepareRepository(String password) async {
    return _onRepository(() async {
      final stopwatch = Stopwatch()..start();
      final result = await FFIBridge.prepareRepository(password);
      _require(result, 'prepareRepository');
      _repoLog('prepareRepository elapsed=${stopwatch.elapsedMilliseconds}ms');
    });
  }

  @override
  Future<List<Map<String, dynamic>>> getSnapshotSummariesBatch(
    List<String> snapshotIDs,
    String password,
  ) async {
    return _onOwnConnection(() async {
      final stopwatch = Stopwatch()..start();
      final resultMap = await FFIBridge.getSnapshotSummariesBatch(
        snapshotIDs,
        password,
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
    String password,
  ) async {
    return _onRepository(() async {
      final stopwatch = Stopwatch()..start();
      final result = await FFIBridge.getSnapshot(snapshotID, password);
      _require(result, 'getSnapshot');
      _repoLog(
        'getSnapshot loaded id=$snapshotID elapsed=${stopwatch.elapsedMilliseconds}ms',
      );
      return Map<String, dynamic>.from(result);
    });
  }

  @override
  Future<Map<String, dynamic>> backup(BackupRequest request) async {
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
    _require(result, 'backup');
    return _resultDataMap(result);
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
    String password, {
    String overwrite = 'if-changed',
    bool dryRun = false,
    bool delete = false,
    bool confirmDelete = false,
    bool sparse = false,
  }) async {
    return _onOwnConnection(() async {
      final result = await FFIBridge.restoreAdvanced(
        snapshotID: snapshotID,
        dest: dest,
        password: password,
        overwrite: overwrite,
        dryRun: dryRun,
        delete: delete,
        confirmDelete: confirmDelete,
        sparse: sparse,
      );
      _require(result, 'restore');
      return _resultDataMap(result);
    });
  }

  @override
  Future<Map<String, dynamic>> check(
    String password, {
    bool readData = false,
  }) async {
    return _onOwnConnection(() async {
      final result = await FFIBridge.checkAdvanced(
        password: password,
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
  Future<Map<String, dynamic>> upgradeRepositoryLayout(String password) async {
    return _onRepository(() async {
      final result = await FFIBridge.upgradeRepositoryLayout(
        password: password,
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
    String password, {
    bool readAllPacks = false,
    bool confirm = false,
  }) async {
    return _onOwnConnection(() async {
      final result = await FFIBridge.repairRepositoryIndex(
        password: password,
        readAllPacks: readAllPacks,
        confirm: confirm,
      );
      _require(result, 'repairIndex');
    });
  }

  @override
  Future<int> unlockRepository(
    String password, {
    bool removeAll = false,
    bool confirm = false,
  }) async {
    return _onOwnConnection(() async {
      final result = await FFIBridge.unlockRepository(
        password: password,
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
    required String password,
    List<String> snapshotIds = const [],
    bool dryRun = true,
    bool forget = false,
    bool confirm = false,
  }) async {
    return _onOwnConnection(() async {
      final result = await FFIBridge.repairSnapshots(
        password: password,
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
    return _onRepository(() async {
      final result = await FFIBridge.copySnapshots(
        sourceRemote: request.sourceRemote,
        sourcePath: request.sourcePath,
        sourcePassword: request.sourcePassword,
        destinationRemote: request.destinationRemote,
        destinationPath: request.destinationPath,
        destinationPassword: request.destinationPassword,
        snapshotIds: request.snapshotIds,
        host: request.host,
        path: request.path,
        tags: request.tags,
      );
      _require(result, 'copySnapshots');
      return _resultDataMap(result);
    });
  }

  @override
  Future<List<RepositoryKeyInfo>> listKeys(String password) async {
    return _onOwnConnection(() async {
      final result = await FFIBridge.listRepositoryKeys(password);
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
    required String password,
    required String newPassword,
    String username = '',
    String hostname = '',
  }) async {
    return _onOwnConnection(() async {
      final result = await FFIBridge.addRepositoryKey(
        password: password,
        newPassword: newPassword,
        username: username,
        hostname: hostname,
      );
      _require(result, 'addKey');
      return (_resultDataMap(result)['id'] ?? '').toString();
    });
  }

  @override
  Future<void> removeKey({required String password, required String id}) async {
    return _onOwnConnection(() async {
      final result = await FFIBridge.removeRepositoryKey(
        password: password,
        id: id,
      );
      _require(result, 'removeKey');
    });
  }

  @override
  Future<void> prune(
    String password,
    String unusedPercent, {
    bool dryRun = false,
    bool repackCacheableOnly = false,
    bool repackUncompressed = false,
    int maxRepackBytes = 0,
    int smallPackBytes = 0,
  }) async {
    return _onOwnConnection(() async {
      final result = await FFIBridge.pruneAdvanced(
        password: password,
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
    String password,
  ) async {
    return _onRepository(() async {
      final stopwatch = Stopwatch()..start();
      final result = await FFIBridge.listDir(snapshotID, browseDir, password);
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
    String password,
  ) async {
    return _onRepository(() async {
      final result = await FFIBridge.extractFile(
        snapshotID,
        filePath,
        password,
      );
      _require(result, 'extractFile');
      return _resultDataMap(result)['local_path'] as String;
    });
  }

  @override
  Future<Map<String, dynamic>> diffSnapshots({
    required String snapshotId1,
    required String snapshotId2,
    required String password,
  }) async {
    return _onOwnConnection(() async {
      final result = await FFIBridge.diffSnapshots(
        snapshotId1: snapshotId1,
        snapshotId2: snapshotId2,
        password: password,
      );
      _require(result, 'diffSnapshots');
      return _resultDataMap(result);
    });
  }

  @override
  Future<List<String>> forgetSnapshots({
    required List<String> snapshotIds,
    required String password,
  }) async {
    return _onOwnConnection(() async {
      final result = await FFIBridge.forgetSnapshots(
        snapshotIds: snapshotIds,
        password: password,
      );
      _require(result, 'forgetSnapshots');
      return List<String>.from(_resultDataMap(result)['forgotten'] ?? const []);
    });
  }

  @override
  Future<Map<String, dynamic>> forgetByPolicy({
    required String password,
    required Map<String, dynamic> policy,
    Map<String, bool>? groupBy,
    bool dryRun = false,
  }) async {
    return _onOwnConnection(() async {
      final result = await FFIBridge.forgetByPolicy(
        password: password,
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
    required String password,
  }) async {
    return _onOwnConnection(() async {
      final result = await FFIBridge.rewriteSnapshot(
        snapshotId: snapshotId,
        excludePaths: excludePaths,
        password: password,
      );
      _require(result, 'rewriteSnapshot');
      return _resultDataMap(result);
    });
  }

  @override
  Future<String> extractFileWithProgress({
    required String snapshotId,
    required String filePath,
    required String password,
    String? parentTreeId,
  }) async {
    return _onOwnConnection(() async {
      final result = await FFIBridge.extractFileWithProgress(
        snapshotId: snapshotId,
        filePath: filePath,
        password: password,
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
    required String password,
    String? destPath,
  }) async {
    return _onOwnConnection(() async {
      final result = await FFIBridge.extractSelection(
        snapshotId: snapshotId,
        paths: paths,
        password: password,
        destPath: destPath,
      );
      _require(result, 'extractSelection');
      return _resultDataMap(result);
    });
  }

  @override
  Future<Map<String, dynamic>> extractSnapshotArchive({
    required String snapshotId,
    required String password,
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
        password: password,
      );
      _require(result, 'extractSnapshotArchive');
      return _resultDataMap(result);
    });
  }

  @override
  Future<Map<String, dynamic>> restoreSnapshotToDirectory({
    required String snapshotId,
    required String password,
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
        password: password,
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
    required String password,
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
        password: password,
        outputPath: outputPath,
      );
      _require(result, 'exportSnapshotArchive');
      return _resultDataMap(result);
    });
  }

  @override
  Future<Map<String, dynamic>> getRepoStats(String password) async {
    return _onOwnConnection(() async {
      final result = await FFIBridge.getRepoStats(password);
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
  Future<void> initRepository(String password) async {
    final result = await _invoke(
      'initRepository',
      payload: {'remote': remote, 'path': path, 'password': password},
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
  Future<void> prepareRepository(String password) async {
    final stopwatch = Stopwatch()..start();
    final result = await _invoke(
      'prepareRepository',
      payload: _payloadWithPath({'password': password}),
    );
    _require(result, 'prepareRepository');
    _repoLog(
      'embedded-local prepareRepository elapsed=${stopwatch.elapsedMilliseconds}ms',
    );
  }

  @override
  Future<List<Map<String, dynamic>>> getSnapshotSummariesBatch(
    List<String> snapshotIDs,
    String password,
  ) async {
    final stopwatch = Stopwatch()..start();
    final resultMap = await _invoke(
      'getSnapshotSummariesBatch',
      payload: _payloadWithPath({
        'snapshotIDs': snapshotIDs,
        'password': password,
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
    String password,
  ) async {
    final stopwatch = Stopwatch()..start();
    final result = await _invoke(
      'getSnapshot',
      payload: _payloadWithPath({
        'snapshotID': snapshotID,
        'password': password,
      }),
    );
    _require(result, 'getSnapshot');
    _repoLog(
      'embedded-local getSnapshot id=$snapshotID elapsed=${stopwatch.elapsedMilliseconds}ms',
    );
    return Map<String, dynamic>.from(result);
  }

  @override
  Future<Map<String, dynamic>> backup(BackupRequest request) async {
    final result = await _invoke(
      'backup',
      payload: _payloadWithPath(request.toMap()),
    );
    _require(result, 'backup');
    return _resultDataMap(result);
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
    String password, {
    String overwrite = 'if-changed',
    bool dryRun = false,
    bool delete = false,
    bool confirmDelete = false,
    bool sparse = false,
  }) async {
    if (overwrite != 'if-changed' ||
        dryRun ||
        delete ||
        confirmDelete ||
        sparse) {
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
        'password': password,
      }),
    );
    _require(result, 'restore');
    return _resultDataMap(result);
  }

  @override
  Future<Map<String, dynamic>> check(
    String password, {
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
      payload: _payloadWithPath({'password': password}),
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
  Future<Map<String, dynamic>> upgradeRepositoryLayout(String password) async {
    final result = await _invoke(
      'upgradeRepositoryLayout',
      payload: _payloadWithPath({'password': password, 'confirm': true}),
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
    String password, {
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
    String password, {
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
    required String password,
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
  Future<List<RepositoryKeyInfo>> listKeys(String password) async {
    throw const FfiException(
      'Repository keys are not available for embedded local repositories.',
      code: 'UNSUPPORTED_PLATFORM',
    );
  }

  @override
  Future<String> addKey({
    required String password,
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
  Future<void> removeKey({required String password, required String id}) async {
    throw const FfiException(
      'Repository keys are not available for embedded local repositories.',
      code: 'UNSUPPORTED_PLATFORM',
    );
  }

  @override
  Future<void> prune(
    String password,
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
        'password': password,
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
    String password,
  ) async {
    final stopwatch = Stopwatch()..start();
    final result = await _invoke(
      'listDir',
      payload: _payloadWithPath({
        'snapshotID': snapshotID,
        'browseDir': browseDir,
        'password': password,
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
    String password,
  ) async {
    final result = await _invoke(
      'extractFile',
      payload: _payloadWithPath({
        'snapshotID': snapshotID,
        'filePath': filePath,
        'password': password,
      }),
    );
    _require(result, 'extractFile');
    return _resultDataMap(result)['local_path'] as String;
  }

  @override
  Future<Map<String, dynamic>> diffSnapshots({
    required String snapshotId1,
    required String snapshotId2,
    required String password,
  }) async {
    final result = await _invoke(
      'diffSnapshots',
      payload: _payloadWithPath({
        'snapshotId1': snapshotId1,
        'snapshotId2': snapshotId2,
        'password': password,
      }),
    );
    _require(result, 'diffSnapshots');
    return _resultDataMap(result);
  }

  @override
  Future<List<String>> forgetSnapshots({
    required List<String> snapshotIds,
    required String password,
  }) async {
    final result = await _invoke(
      'forgetSnapshots',
      payload: _payloadWithPath({
        'snapshotIds': snapshotIds,
        'password': password,
      }),
    );
    _require(result, 'forgetSnapshots');
    return List<String>.from(_resultDataMap(result)['forgotten'] ?? const []);
  }

  @override
  Future<Map<String, dynamic>> forgetByPolicy({
    required String password,
    required Map<String, dynamic> policy,
    Map<String, bool>? groupBy,
    bool dryRun = false,
  }) async {
    final result = await _invoke(
      'forgetByPolicy',
      payload: _payloadWithPath({
        'password': password,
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
    required String password,
  }) async {
    final result = await _invoke(
      'rewriteSnapshot',
      payload: _payloadWithPath({
        'snapshotId': snapshotId,
        'excludePaths': excludePaths,
        'password': password,
      }),
    );
    _require(result, 'rewriteSnapshot');
    return _resultDataMap(result);
  }

  @override
  Future<String> extractFileWithProgress({
    required String snapshotId,
    required String filePath,
    required String password,
    String? parentTreeId,
  }) async {
    final result = await _invoke(
      'extractFileWithProgress',
      payload: _payloadWithPath({
        'snapshotID': snapshotId,
        'filePath': filePath,
        'password': password,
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
    required String password,
    String? destPath,
  }) async {
    final result = await _invoke(
      'extractSelection',
      payload: _payloadWithPath({
        'snapshotID': snapshotId,
        'paths': paths,
        'password': password,
        if (destPath != null) 'destPath': destPath,
      }),
    );
    _require(result, 'extractSelection');
    return _resultDataMap(result);
  }

  @override
  Future<Map<String, dynamic>> extractSnapshotArchive({
    required String snapshotId,
    required String password,
  }) {
    throw const FfiException(
      'Browser snapshot archive downloads are not available for embedded local repositories.',
      code: 'UNSUPPORTED_PLATFORM',
    );
  }

  @override
  Future<Map<String, dynamic>> restoreSnapshotToDirectory({
    required String snapshotId,
    required String password,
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
    required String password,
    required String outputPath,
  }) {
    throw const FfiException(
      'Native snapshot ZIP export is not available for embedded local repositories.',
      code: 'UNSUPPORTED_PLATFORM',
    );
  }

  @override
  Future<Map<String, dynamic>> getRepoStats(String password) async {
    final result = await _invoke(
      'getRepoStats',
      payload: _payloadWithPath({'password': password}),
    );
    _require(result, 'getRepoStats');
    return _resultDataMap(result);
  }
}
