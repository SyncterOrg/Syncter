import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../features/dashboard/data/repository_config_service.dart';
import '../../features/setup/data/oauth_service.dart';
import 'bridge.dart';

part 'repository.g.dart';

int _parseInt(dynamic raw) {
  if (raw is int) return raw;
  if (raw is num) return raw.toInt();
  if (raw is String) return int.tryParse(raw.trim()) ?? 0;
  return 0;
}

double _parseDouble(dynamic raw) {
  if (raw is double) return raw;
  if (raw is num) return raw.toDouble();
  if (raw is String) return double.tryParse(raw.trim()) ?? 0;
  return 0;
}

bool _parseBool(dynamic raw) {
  if (raw is bool) return raw;
  if (raw is num) return raw != 0;
  if (raw is String) return raw.toLowerCase() == 'true';
  return false;
}

List<String> _normalizeStringList(Iterable<String> values) {
  final seen = <String>{};
  final result = <String>[];
  for (final raw in values) {
    final value = raw.trim();
    if (value.isEmpty || !seen.add(value)) continue;
    result.add(value);
  }
  return result;
}

class BackupRequest {
  final List<String> sources;
  final String password;
  final List<String> tags;
  final List<String> includePatterns;
  final List<String> excludePatterns;
  final List<String> excludePaths;
  final List<String> excludeIfPresent;
  final bool skipIfUnchanged;
  final bool dryRun;
  final bool oneFileSystem;
  final bool caseInsensitiveMatch;
  final String excludeLargerThan;
  final String compression;

  const BackupRequest({
    required this.sources,
    required this.password,
    this.tags = const [],
    this.includePatterns = const [],
    this.excludePatterns = const [],
    this.excludePaths = const [],
    this.excludeIfPresent = const [],
    this.skipIfUnchanged = false,
    this.dryRun = false,
    this.oneFileSystem = false,
    this.caseInsensitiveMatch = false,
    this.excludeLargerThan = '',
    this.compression = 'auto',
  });

  BackupRequest copyWith({
    List<String>? sources,
    String? password,
    List<String>? tags,
    List<String>? includePatterns,
    List<String>? excludePatterns,
    List<String>? excludePaths,
    List<String>? excludeIfPresent,
    bool? skipIfUnchanged,
    bool? dryRun,
    bool? oneFileSystem,
    bool? caseInsensitiveMatch,
    String? excludeLargerThan,
    String? compression,
  }) => BackupRequest(
    sources: sources ?? this.sources,
    password: password ?? this.password,
    tags: tags ?? this.tags,
    includePatterns: includePatterns ?? this.includePatterns,
    excludePatterns: excludePatterns ?? this.excludePatterns,
    excludePaths: excludePaths ?? this.excludePaths,
    excludeIfPresent: excludeIfPresent ?? this.excludeIfPresent,
    skipIfUnchanged: skipIfUnchanged ?? this.skipIfUnchanged,
    dryRun: dryRun ?? this.dryRun,
    oneFileSystem: oneFileSystem ?? this.oneFileSystem,
    caseInsensitiveMatch: caseInsensitiveMatch ?? this.caseInsensitiveMatch,
    excludeLargerThan: excludeLargerThan ?? this.excludeLargerThan,
    compression: compression ?? this.compression,
  );

  Map<String, dynamic> toMap() => {
    'sources': _normalizeStringList(sources),
    'password': password.trim(),
    'tags': _normalizeStringList(tags),
    'include_patterns': _normalizeStringList(includePatterns),
    'exclude_patterns': _normalizeStringList(excludePatterns),
    'exclude_paths': _normalizeStringList(excludePaths),
    'exclude_if_present': _normalizeStringList(excludeIfPresent),
    'skip_if_unchanged': skipIfUnchanged,
    'dry_run': dryRun,
    'one_file_system': oneFileSystem,
    'case_insensitive_match': caseInsensitiveMatch,
    'exclude_larger_than': excludeLargerThan.trim(),
    'compression': compression.trim().isEmpty ? 'auto' : compression.trim(),
  };
}

class BackupProgress {
  final String messageType;
  final bool running;
  final String phase;
  final int secondsElapsed;
  final int secondsRemaining;
  final double percentDone;
  final int totalFiles;
  final int filesDone;
  final int totalBytes;
  final int bytesDone;

  const BackupProgress({
    this.messageType = 'status',
    this.running = false,
    this.phase = '',
    this.secondsElapsed = 0,
    this.secondsRemaining = 0,
    this.percentDone = 0,
    this.totalFiles = 0,
    this.filesDone = 0,
    this.totalBytes = 0,
    this.bytesDone = 0,
  });

  factory BackupProgress.fromMap(Map<String, dynamic> map) {
    final percent = _parseDouble(map['percent_done']).clamp(0, 1).toDouble();
    return BackupProgress(
      messageType: (map['message_type'] as String?)?.trim().isNotEmpty == true
          ? map['message_type'] as String
          : 'status',
      running: _parseBool(map['running']),
      phase: (map['phase'] as String?)?.trim() ?? '',
      secondsElapsed: _parseInt(map['seconds_elapsed']),
      secondsRemaining: _parseInt(map['seconds_remaining']),
      percentDone: percent,
      totalFiles: _parseInt(map['total_files']),
      filesDone: _parseInt(map['files_done']),
      totalBytes: _parseInt(map['total_bytes']),
      bytesDone: _parseInt(map['bytes_done']),
    );
  }

  BackupProgress copyWith({
    String? messageType,
    bool? running,
    String? phase,
    int? secondsElapsed,
    int? secondsRemaining,
    double? percentDone,
    int? totalFiles,
    int? filesDone,
    int? totalBytes,
    int? bytesDone,
  }) => BackupProgress(
    messageType: messageType ?? this.messageType,
    running: running ?? this.running,
    phase: phase ?? this.phase,
    secondsElapsed: secondsElapsed ?? this.secondsElapsed,
    secondsRemaining: secondsRemaining ?? this.secondsRemaining,
    percentDone: percentDone ?? this.percentDone,
    totalFiles: totalFiles ?? this.totalFiles,
    filesDone: filesDone ?? this.filesDone,
    totalBytes: totalBytes ?? this.totalBytes,
    bytesDone: bytesDone ?? this.bytesDone,
  );

  bool get hasByteProgress => totalBytes > 0 || bytesDone > 0;

  bool get hasFileProgress => totalFiles > 0 || filesDone > 0;

  double get bytesPerSecond {
    if (secondsElapsed <= 0 || bytesDone <= 0) return 0;
    return bytesDone / secondsElapsed;
  }
}

abstract final class ResticExitCode {
  static const int success = 0;
  static const int failure = 1;
  static const int goRuntimeError = 2;
  static const int incompleteSourceData = 3;
  static const int repositoryDoesNotExist = 10;
  static const int repositoryLocked = 11;
  static const int wrongPassword = 12;
  static const int interrupted = 130;

  static const Set<int> knownValues = {
    success,
    failure,
    goRuntimeError,
    incompleteSourceData,
    repositoryDoesNotExist,
    repositoryLocked,
    wrongPassword,
    interrupted,
  };

  static bool isKnown(int code) => knownValues.contains(code);
}

// ── Typed FFI exception ───────────────────────────────────────────────────────
class FfiException implements Exception {
  final String message;
  final String? code;
  final int? exitCode;

  const FfiException(this.message, {this.code, this.exitCode});

  bool get isWrongPassword =>
      code == 'WRONG_PASSWORD' ||
      code == 'AUTH_ERROR' ||
      exitCode == ResticExitCode.wrongPassword;

  bool get isRepositoryMissing =>
      code == 'NOT_INITIALIZED' ||
      code == 'REPOSITORY_DOES_NOT_EXIST' ||
      exitCode == ResticExitCode.repositoryDoesNotExist;

  bool get isRepositoryLocked =>
      code == 'REPOSITORY_LOCKED' ||
      exitCode == ResticExitCode.repositoryLocked;

  bool get isInterrupted => exitCode == ResticExitCode.interrupted;

  bool get isIncompleteSourceData =>
      code == 'INCOMPLETE_SOURCE_DATA' ||
      exitCode == ResticExitCode.incompleteSourceData;

  bool get isRemoteAuthExpired =>
      code == 'REMOTE_AUTH_EXPIRED' || _looksLikeExpiredRemoteAuth(message);

  @override
  String toString() {
    final labels = <String>[];
    if (code != null) labels.add(code!);
    if (exitCode != null) labels.add('exit $exitCode');
    return labels.isEmpty ? message : '[${labels.join(', ')}] $message';
  }
}

int? _parseExitCode(dynamic raw) {
  if (raw is int) return raw;
  if (raw is num) return raw.toInt();
  if (raw is String) return int.tryParse(raw.trim());
  return null;
}

bool _looksLikeExpiredRemoteAuth(String? message) {
  final normalized = message?.trim().toLowerCase();
  if (normalized == null || normalized.isEmpty) {
    return false;
  }
  return normalized.contains('invalid_grant') ||
      normalized.contains('token expired') ||
      normalized.contains("couldn't fetch token") ||
      normalized.contains('could not fetch token') ||
      normalized.contains('config reconnect');
}

String? _normalizedFfiErrorCode(String? code, String? message) {
  if (code == 'REMOTE_AUTH_EXPIRED' || _looksLikeExpiredRemoteAuth(message)) {
    return 'REMOTE_AUTH_EXPIRED';
  }
  return code;
}

void _require(Map<String, dynamic> result, String context) {
  final hasExitCode = result.containsKey('exit_code');
  final exitCode = _parseExitCode(result['exit_code']);
  final hasMalformedExitCode = hasExitCode && exitCode == null;
  final hasKnownExitCode = exitCode != null && ResticExitCode.isKnown(exitCode);
  final exitCodeIndicatesFailure =
      hasExitCode &&
      (hasMalformedExitCode ||
          !hasKnownExitCode ||
          exitCode != ResticExitCode.success);

  if (result['success'] != true || exitCodeIndicatesFailure) {
    final rawMessage = (result['error'] as String?)?.trim();
    final code = _normalizedFfiErrorCode(
      result['code'] as String?,
      rawMessage,
    );
    final message = code == 'REMOTE_AUTH_EXPIRED'
        ? 'Cloud authentication expired. Reconnect the cloud account and try again.'
        : rawMessage?.isNotEmpty == true
        ? rawMessage!
        : hasMalformedExitCode
        ? '$context failed (unexpected restic exit code: ${result['exit_code']})'
        : exitCode != null
        ? '$context failed with restic exit code $exitCode'
        : '$context failed (unknown error)';
    throw FfiException(message, code: code, exitCode: exitCode);
  }
}

void _repoLog(String message) {
  if (!kDebugMode) return;
  debugPrint('[FFIRepository] $message');
}

class DirectoryEntriesResult {
  final String? treeId;
  final List<Map<String, dynamic>> entries;

  const DirectoryEntriesResult({required this.entries, this.treeId});
}

class FFIRepository {
  FFIRepository(this._oauthService, this._repositoryConfigService);

  final OAuthService _oauthService;
  final RepositoryConfigService _repositoryConfigService;
  String? _connectedRemote;
  String? _connectedPath;
  Future<void>? _prepareFuture;
  String? _prepareKey;
  final Map<String, String> _registeredRemoteConfigs = {};
  final Map<String, String> _effectiveRemoteConfigs = {};

  bool isConnectedTo(String remote, String path) {
    return _connectedRemote == remote.trim() && _connectedPath == path.trim();
  }

  Future<void> connect(String remote, String path) async {
    await connectWithStoredConfig(remote, path);
  }

  Future<void> connectWithStoredConfig(
    String remote,
    String path, {
    String? serializedRemoteConfig,
  }) async {
    final stopwatch = Stopwatch()..start();
    final normalizedRemote = remote.trim();
    final normalizedPath = path.trim();
    final callerConfig = serializedRemoteConfig?.trim();
    final cachedConfig = _effectiveRemoteConfigs[normalizedRemote];
    var effectiveConfig = cachedConfig ?? callerConfig;

    effectiveConfig = await _refreshRemoteConfigIfNeeded(
      remote: normalizedRemote,
      path: normalizedPath,
      serializedRemoteConfig: effectiveConfig,
      forceRefresh: false,
    );

    await _restoreRemoteConfigIfNeeded(
      normalizedRemote,
      effectiveConfig,
    );

    if (isConnectedTo(normalizedRemote, normalizedPath)) {
      _repoLog(
        'connect reuse remote=$normalizedRemote path=$normalizedPath elapsed=${stopwatch.elapsedMilliseconds}ms',
      );
      return;
    }

    try {
      final result = await FFIBridge.connect(normalizedRemote, normalizedPath);
      _require(result, 'connect');
    } on FfiException catch (error) {
      if (!error.isRemoteAuthExpired ||
          effectiveConfig == null ||
          effectiveConfig.isEmpty) {
        rethrow;
      }

      final refreshedConfig = await _refreshRemoteConfigIfNeeded(
        remote: normalizedRemote,
        path: normalizedPath,
        serializedRemoteConfig: effectiveConfig,
        forceRefresh: true,
      );

      if (refreshedConfig == null || refreshedConfig == effectiveConfig) {
        rethrow;
      }

      await _restoreRemoteConfigIfNeeded(normalizedRemote, refreshedConfig);
      final retry = await FFIBridge.connect(normalizedRemote, normalizedPath);
      _require(retry, 'connect');
      effectiveConfig = refreshedConfig;
    }

    _connectedRemote = normalizedRemote;
    _connectedPath = normalizedPath;
    _prepareFuture = null;
    _prepareKey = null;
    _repoLog(
      'connect remote=$normalizedRemote path=$normalizedPath elapsed=${stopwatch.elapsedMilliseconds}ms',
    );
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
      _effectiveRemoteConfigs[remote] = raw;
      return raw;
    }

    try {
      final refreshedConfig = await _oauthService.refreshRcloneConfig(config);
      final refreshedRaw = jsonEncode(refreshedConfig);
      _effectiveRemoteConfigs[remote] = refreshedRaw;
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
    final updated = await _repositoryConfigService.updateRcloneConfigForLocation(
      remoteName: remote,
      path: path,
      rcloneConfig: serializedRemoteConfig,
    );
    _repoLog('persist refreshed config remote=$remote path=$path updated=$updated');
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

    _effectiveRemoteConfigs[remote] = raw;

    if (_registeredRemoteConfigs[remote] == raw) {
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
    _registeredRemoteConfigs[remote] = raw;
    _repoLog('registerRemote restored remote=$remote keys=${config.length}');
  }

  Future<void> initRepository(
    String remote,
    String path,
    String password,
  ) async {
    final normalizedRemote = remote.trim();
    final normalizedPath = path.trim();
    final result = await FFIBridge.initRepository(
      normalizedRemote,
      normalizedPath,
      password,
    );
    _require(result, 'initRepository');
    _connectedRemote = normalizedRemote;
    _connectedPath = normalizedPath;
  }

  Future<List<String>> listSnapshots() async {
    final stopwatch = Stopwatch()..start();
    final result = await FFIBridge.listSnapshots();
    _require(result, 'listSnapshots');
    final data = List<String>.from(result['data'] as List? ?? const []);
    _repoLog(
      'listSnapshots loaded count=${data.length} elapsed=${stopwatch.elapsedMilliseconds}ms',
    );
    return data;
  }

  Future<void> prepareRepository(String password) async {
    final stopwatch = Stopwatch()..start();
    final prepareKey =
        '${_connectedRemote ?? ''}|${_connectedPath ?? ''}|${password.trim()}';
    final inFlight = _prepareFuture;
    if (inFlight != null && _prepareKey == prepareKey) {
      _repoLog('prepareRepository joined in-flight key=$prepareKey');
      return inFlight;
    }

    late final Future<void> future;
    future = (() async {
      final result = await FFIBridge.prepareRepository(password);
      _require(result, 'prepareRepository');
      _repoLog('prepareRepository elapsed=${stopwatch.elapsedMilliseconds}ms');
    })().whenComplete(() {
      if (identical(_prepareFuture, future)) {
        _prepareFuture = null;
        _prepareKey = null;
      }
    });

    _prepareFuture = future;
    _prepareKey = prepareKey;
    return future;
  }

  Future<List<Map<String, dynamic>>> getSnapshotSummariesBatch(
    List<String> snapshotIDs,
    String password,
  ) async {
    final stopwatch = Stopwatch()..start();
    final normalizedIds = List<String>.from(snapshotIDs);
    if (normalizedIds.isEmpty) {
      _repoLog('getSnapshotSummariesBatch empty elapsed=0ms');
      return const [];
    }
    final resultMap = await FFIBridge.getSnapshotSummariesBatch(
      normalizedIds,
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
  }

  Future<Map<String, dynamic>> getSnapshot(
    String snapshotID,
    String password,
  ) async {
    final stopwatch = Stopwatch()..start();
    final result = await FFIBridge.getSnapshot(snapshotID, password);
    _require(result, 'getSnapshot');
    _repoLog(
      'getSnapshot loaded id=$snapshotID elapsed=${stopwatch.elapsedMilliseconds}ms',
    );
    return Map<String, dynamic>.from(result);
  }

  /// Returns snapshot data: `{snapshot_id, size, files}`.
  /// Throws [FfiException] on any backend error so callers don't have to
  /// inspect the returned map — every failure path is surfaced.
  Future<Map<String, dynamic>> backup(BackupRequest request) async {
    final result = await FFIBridge.backup(request.toMap());
    _require(result, 'backup');
    return result['data'] as Map<String, dynamic>? ?? result;
  }

  Future<BackupProgress> getBackupProgress() async {
    final result = await FFIBridge.getBackupProgress();
    _require(result, 'getBackupProgress');
    final data = result['data'] as Map<String, dynamic>? ?? result;
    return BackupProgress.fromMap(data);
  }

  Future<Map<String, dynamic>> restore(
    String snapshotID,
    String dest,
    String password,
  ) async {
    final result = await FFIBridge.restore(snapshotID, dest, password);
    _require(result, 'restore');
    return result['data'] as Map<String, dynamic>? ?? result;
  }

  Future<Map<String, dynamic>> check(String password) async {
    final result = await FFIBridge.check(password);
    _require(result, 'check');
    return result['data'] as Map<String, dynamic>? ?? result;
  }

  Future<void> prune(String password, String unusedPercent) async {
    final result = await FFIBridge.prune(password, unusedPercent);
    _require(result, 'prune');
  }

  Future<void> disconnect() async {
    final result = await FFIBridge.disconnect();
    _require(result, 'disconnect');
    _connectedRemote = null;
    _connectedPath = null;
    _prepareFuture = null;
    _prepareKey = null;
  }

  /// Registers a new rclone remote by writing [config] key-value pairs to the
  /// rclone config file on disk via the Go FFI export `RcloneRegisterRemote`.
  Future<void> registerRemote(
    String remoteName,
    Map<String, String> config,
  ) async {
    final result = await FFIBridge.registerRemote(remoteName, config);
    _require(result, 'registerRemote');
    final serialized = jsonEncode(config);
    _effectiveRemoteConfigs[remoteName] = serialized;
    _registeredRemoteConfigs[remoteName] = serialized;
  }

  // ── iCloud Drive authentication ────────────────────────────────────────────

  /// Initiates iCloud Drive authentication.
  ///
  /// The returned map always has `status`: either `"complete"` (done) or
  /// `"needs_2fa"` (call [iCloudSubmit2FA] next).
  Future<Map<String, dynamic>> iCloudAuth({
    required String remoteName,
    required String appleId,
    required String password,
  }) async {
    final result = await FFIBridge.iCloudAuth(
      remoteName: remoteName,
      appleId: appleId,
      password: password,
    );
    if (result['success'] != true) {
      final msg = (result['error'] as String?)?.isNotEmpty == true
          ? result['error'] as String
          : 'iCloud authentication failed';
      throw FfiException(msg, code: result['code'] as String?);
    }
    return (result['data'] as Map<String, dynamic>?) ?? {};
  }

  /// Submits the 2FA code after [iCloudAuth] returned `{ status: "needs_2fa" }`.
  Future<void> iCloudSubmit2FA(String code) async {
    final result = await FFIBridge.iCloudSubmit2FA(code);
    _require(result, 'iCloudSubmit2FA');
  }

  /// Lists entries in [browseDir] inside [snapshotID].
  /// Returns a tree ID plus a list of `{name, type, size, mtime}` maps.
  Future<DirectoryEntriesResult> listDir(
    String snapshotID,
    String browseDir,
    String password,
  ) async {
    final stopwatch = Stopwatch()..start();
    final result = await FFIBridge.listDir(snapshotID, browseDir, password);
    _require(result, 'listDir');
    final data = result['data'];
    String? treeId;
    List<Map<String, dynamic>> entries;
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
      final inferredTreeId = (entries.first['_parent_tree_id'] as String?)?.trim();
      if (inferredTreeId != null && inferredTreeId.isNotEmpty) {
        treeId = inferredTreeId;
      }
    }
    _repoLog(
      'listDir snapshot=$snapshotID dir=$browseDir elapsed=${stopwatch.elapsedMilliseconds}ms treeId=${treeId ?? ''}',
    );
    return DirectoryEntriesResult(entries: entries, treeId: treeId);
  }

  /// Extracts [filePath] from [snapshotID] to a temp location and returns the
  /// local filesystem path to the extracted file.
  Future<String> extractFile(
    String snapshotID,
    String filePath,
    String password,
  ) async {
    final result = await FFIBridge.extractFile(snapshotID, filePath, password);
    _require(result, 'extractFile');
    return (result['data'] as Map<String, dynamic>)['local_path'] as String;
  }

  // ========================================================================
  // NEW: Diff, Forget, Rewrite, Extract with progress
  // ========================================================================

  /// Computes the diff between two snapshots. Returns a map with `changes`
  /// (list of `{path, modifier}`) and `stats` (`{changed_files, added, removed}`).
  Future<Map<String, dynamic>> diffSnapshots({
    required String snapshotId1,
    required String snapshotId2,
    required String password,
  }) async {
    final result = await FFIBridge.diffSnapshots(
      snapshotId1: snapshotId1,
      snapshotId2: snapshotId2,
      password: password,
    );
    _require(result, 'diffSnapshots');
    return result['data'] as Map<String, dynamic>;
  }

  /// Forget (delete) specific snapshots by their IDs.
  Future<List<String>> forgetSnapshots({
    required List<String> snapshotIds,
    required String password,
  }) async {
    final result = await FFIBridge.forgetSnapshots(
      snapshotIds: snapshotIds,
      password: password,
    );
    _require(result, 'forgetSnapshots');
    final data = result['data'] as Map<String, dynamic>;
    return List<String>.from(data['forgotten'] ?? []);
  }

  /// Forget snapshots according to a retention policy.
  /// Returns `{groups, removed, dry_run}`.
  Future<Map<String, dynamic>> forgetByPolicy({
    required String password,
    required Map<String, dynamic> policy,
    Map<String, bool>? groupBy,
    bool dryRun = false,
  }) async {
    final result = await FFIBridge.forgetByPolicy(
      password: password,
      policy: policy,
      groupBy: groupBy,
      dryRun: dryRun,
    );
    _require(result, 'forgetByPolicy');
    return result['data'] as Map<String, dynamic>;
  }

  /// Rewrite a snapshot by excluding the given paths. Returns `{new_snapshot_id,
  /// excluded_paths, snapshot_size: {file_count, file_size}}`.
  Future<Map<String, dynamic>> rewriteSnapshot({
    required String snapshotId,
    required List<String> excludePaths,
    required String password,
  }) async {
    final result = await FFIBridge.rewriteSnapshot(
      snapshotId: snapshotId,
      excludePaths: excludePaths,
      password: password,
    );
    _require(result, 'rewriteSnapshot');
    return result['data'] as Map<String, dynamic>;
  }

  /// Extract a single file with progress tracking (restorer-based).
  Future<String> extractFileWithProgress({
    required String snapshotId,
    required String filePath,
    required String password,
    String? parentTreeId,
  }) async {
    final result = await FFIBridge.extractFileWithProgress(
      snapshotId: snapshotId,
      filePath: filePath,
      password: password,
      parentTreeId: parentTreeId,
    );
    _require(result, 'extractFileWithProgress');
    return (result['data'] as Map<String, dynamic>)['local_path'] as String;
  }

  /// Poll the current extract/restore progress.
  Future<Map<String, dynamic>> getExtractProgress() async {
    final result = await FFIBridge.getExtractProgress();
    _require(result, 'getExtractProgress');
    return result['data'] as Map<String, dynamic>;
  }

  /// Extract multiple files/folders to a destination path.
  Future<Map<String, dynamic>> extractSelection({
    required String snapshotId,
    required List<String> paths,
    required String password,
    String? destPath,
  }) async {
    final result = await FFIBridge.extractSelection(
      snapshotId: snapshotId,
      paths: paths,
      password: password,
      destPath: destPath,
    );
    _require(result, 'extractSelection');
    return result['data'] as Map<String, dynamic>;
  }
}

@Riverpod(keepAlive: true)
FFIRepository ffiRepository(Ref ref) {
  return FFIRepository(
    ref.watch(oAuthServiceProvider),
    ref.watch(repositoryConfigServiceProvider),
  );
}
