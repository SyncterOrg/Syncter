import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode, kIsWeb;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../features/auth/data/sync_client_service.dart';
import '../../features/dashboard/data/repository_config_service.dart';
import '../../features/setup/data/oauth_service.dart';
import '../platform/app_runtime.dart';
import 'bridge_platform.dart';
import 'connection_lock.dart';
import 'repository_target.dart';

part 'repository_transport.dart';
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
  final bool useFsSnapshot;
  final String excludeLargerThan;
  final String compression;
  final String browserUploadSessionId;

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
    this.useFsSnapshot = false,
    this.excludeLargerThan = '',
    this.compression = 'auto',
    this.browserUploadSessionId = '',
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
    bool? useFsSnapshot,
    String? excludeLargerThan,
    String? compression,
    String? browserUploadSessionId,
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
    useFsSnapshot: useFsSnapshot ?? this.useFsSnapshot,
    excludeLargerThan: excludeLargerThan ?? this.excludeLargerThan,
    compression: compression ?? this.compression,
    browserUploadSessionId:
        browserUploadSessionId ?? this.browserUploadSessionId,
  );

  /// Inverse of [toMap]; missing keys take the constructor defaults.
  factory BackupRequest.fromMap(Map<String, dynamic> map) {
    List<String> list(String key) =>
        (map[key] as List? ?? const []).map((v) => '$v').toList();
    return BackupRequest(
      sources: list('sources'),
      password: (map['password'] as String?) ?? '',
      tags: list('tags'),
      includePatterns: list('include_patterns'),
      excludePatterns: list('exclude_patterns'),
      excludePaths: list('exclude_paths'),
      excludeIfPresent: list('exclude_if_present'),
      skipIfUnchanged: map['skip_if_unchanged'] == true,
      dryRun: map['dry_run'] == true,
      oneFileSystem: map['one_file_system'] == true,
      caseInsensitiveMatch: map['case_insensitive_match'] == true,
      useFsSnapshot: map['use_fs_snapshot'] == true,
      excludeLargerThan: (map['exclude_larger_than'] as String?) ?? '',
      compression: (map['compression'] as String?) ?? 'auto',
    );
  }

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
    'use_fs_snapshot': useFsSnapshot,
    'exclude_larger_than': excludeLargerThan.trim(),
    'compression': compression.trim().isEmpty ? 'auto' : compression.trim(),
    if (browserUploadSessionId.trim().isNotEmpty)
      'browser_upload_session_id': browserUploadSessionId.trim(),
  };
}

class BrowserUploadFile {
  final String name;
  final Uint8List? bytes;
  final String relativePath;
  final int size;
  final int? modifiedAtMillis;
  final String browserFileToken;

  BrowserUploadFile({
    required this.name,
    this.bytes,
    this.relativePath = '',
    int? size,
    this.modifiedAtMillis,
    this.browserFileToken = '',
  }) : size = size ?? (bytes?.lengthInBytes ?? 0),
       assert(
         bytes != null || browserFileToken != '',
         'Browser upload files need bytes or a browser file token.',
       );

  int get byteLength => bytes?.lengthInBytes ?? size;

  bool get hasBrowserFileToken => browserFileToken.trim().isNotEmpty;

  Map<String, dynamic> toMap() => {
    'name': name,
    'relativePath': relativePath.trim(),
    'size': size,
    if (bytes != null) 'bytesBase64': base64Encode(bytes!),
    if (modifiedAtMillis != null) 'modifiedAtMillis': modifiedAtMillis,
    if (hasBrowserFileToken) 'browserFileToken': browserFileToken.trim(),
  };
}

class BrowserUploadSession {
  final String sessionId;
  final List<String> sources;
  final int totalFiles;
  final int totalBytes;

  const BrowserUploadSession({
    required this.sessionId,
    required this.sources,
    required this.totalFiles,
    required this.totalBytes,
  });

  factory BrowserUploadSession.fromMap(Map<String, dynamic> map) {
    return BrowserUploadSession(
      sessionId: (map['session_id'] as String? ?? '').trim(),
      sources: List<String>.from(map['sources'] as List? ?? const []),
      totalFiles: _parseInt(map['total_files']),
      totalBytes: _parseInt(map['total_bytes']),
    );
  }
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

  /// The engine judged the failure temporary (network drop, busy or
  /// unplugged repository): worth retrying on its own with backoff.
  final bool retryable;

  const FfiException(
    this.message, {
    this.code,
    this.exitCode,
    this.retryable = false,
  });

  /// Stopped by the user ([FFIRepository.cancelOperation]), not a failure.
  bool get isCancelled => code == 'CANCELLED';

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

/// Whether [error] is a temporary failure worth retrying on its own: the
/// engine's judgement for engine errors, a network error otherwise.
/// Kinds of engine operation [FFIRepository.cancelOperation] stops. They
/// match the Go side's opcancel constants.
abstract final class EngineOperation {
  static const backup = 'backup';
  static const restore = 'restore'; // restore to a folder, archive export
  static const extract = 'extract'; // files and selections from the browser
  static const check = 'check';
  static const prune = 'prune';
  static const repair = 'repair';
  static const forget = 'forget';
  static const rewrite = 'rewrite';
  static const layout = 'layout';
  static const copy = 'copy';
  static const diff = 'diff';
  static const stats = 'stats';
}

bool isRetryableError(Object error) {
  if (error is FfiException) return error.retryable;
  if (error is TimeoutException) return true;
  final text = '$error';
  return text.contains('SocketException') ||
      text.contains('HandshakeException') ||
      text.contains('ClientException');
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
    final code = _normalizedFfiErrorCode(result['code'] as String?, rawMessage);
    final message = code == 'REMOTE_AUTH_EXPIRED'
        ? 'Cloud authentication expired. Reconnect the cloud account and try again.'
        : rawMessage?.isNotEmpty == true
        ? rawMessage!
        : hasMalformedExitCode
        ? '$context failed (unexpected restic exit code: ${result['exit_code']})'
        : exitCode != null
        ? '$context failed with restic exit code $exitCode'
        : '$context failed (unknown error)';
    throw FfiException(
      message,
      code: code,
      exitCode: exitCode,
      retryable: result['retryable'] == true,
    );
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

enum RepositoryTransportKind { bridge, embeddedLocal }

/// Embedded web local repositories execute against the server-host filesystem,
/// so they bypass the normal bridge transport and use the embedded-local path.
RepositoryTransportKind repositoryTransportKindFor({
  required AppVariant variant,
  required String remote,
}) {
  final normalizedRemote = remote.trim().toLowerCase();
  final isLocalRemote = normalizedRemote.isEmpty || normalizedRemote == 'local';
  if (variant == AppVariant.webEmbedded && isLocalRemote) {
    return RepositoryTransportKind.embeddedLocal;
  }
  return RepositoryTransportKind.bridge;
}

class SnapshotCopyRequest {
  const SnapshotCopyRequest({
    required this.sourceRemote,
    required this.sourcePath,
    required this.sourcePassword,
    required this.destinationRemote,
    required this.destinationPath,
    required this.destinationPassword,
    this.snapshotIds = const [],
    this.host = '',
    this.path = '',
    this.tags = const [],
  });

  final String sourceRemote;
  final String sourcePath;
  final String sourcePassword;
  final String destinationRemote;
  final String destinationPath;
  final String destinationPassword;
  final List<String> snapshotIds;
  final String host;
  final String path;
  final List<String> tags;
}

class RepositoryKeyInfo {
  const RepositoryKeyInfo({
    required this.id,
    required this.current,
    this.username = '',
    this.hostname = '',
    this.createdAt,
  });

  final String id;
  final bool current;
  final String username;
  final String hostname;
  final DateTime? createdAt;

  factory RepositoryKeyInfo.fromMap(Map<String, dynamic> json) {
    final rawCreated = json['created'];
    return RepositoryKeyInfo(
      id: (json['id'] ?? '').toString(),
      current: json['current'] == true,
      username: (json['username'] ?? '').toString(),
      hostname: (json['hostname'] ?? '').toString(),
      createdAt: rawCreated is String ? DateTime.tryParse(rawCreated) : null,
    );
  }

  String get shortId => id.length >= 8 ? id.substring(0, 8) : id;
}

class FFIRepository {
  FFIRepository(
    OAuthService oauthService,
    RepositoryConfigService repositoryConfigService,
    this._syncClientService,
  ) : _bridgeRemoteConfigState = _BridgeRemoteConfigState() {
    _bridgeRemoteConfigCoordinator = _BridgeRemoteConfigCoordinator(
      oauthService,
      repositoryConfigService,
      _bridgeRemoteConfigState,
    );
  }

  FFIRepository._view(FFIRepository root, _RepositoryTransport transport)
    : _syncClientService = root._syncClientService,
      _bridgeRemoteConfigState = root._bridgeRemoteConfigState {
    _bridgeRemoteConfigCoordinator = root._bridgeRemoteConfigCoordinator;
    _setConnectedTransport(transport);
  }

  final SyncClientService _syncClientService;
  final _BridgeRemoteConfigState _bridgeRemoteConfigState;
  late final _BridgeRemoteConfigCoordinator _bridgeRemoteConfigCoordinator;
  _RepositoryTransport? _transport;
  String? _connectedRemote;
  String? _connectedPath;
  Future<void>? _prepareFuture;
  String? _prepareKey;

  bool isConnectedTo(String remote, String path) {
    return _connectedRemote == remote.trim() && _connectedPath == path.trim();
  }

  void _clearConnection() {
    _transport = null;
    _connectedRemote = null;
    _connectedPath = null;
    _prepareFuture = null;
    _prepareKey = null;
  }

  void _setConnectedTransport(_RepositoryTransport transport) {
    _transport = transport;
    _connectedRemote = transport.remote;
    _connectedPath = transport.path;
    _prepareFuture = null;
    _prepareKey = null;
  }

  _RepositoryTransport _requireConnectedTransport(String operation) {
    final transport = _transport;
    if (transport == null) {
      throw FfiException(
        '$operation requires a connected repository',
        code: 'NOT_CONNECTED',
      );
    }
    return transport;
  }

  _RepositoryTransport _createTransport(String remote, String path) {
    switch (repositoryTransportKindFor(
      variant: AppRuntime.variant,
      remote: remote,
    )) {
      case RepositoryTransportKind.bridge:
        return _BridgeRepositoryTransport(
          remote: remote,
          path: path,
          remoteConfigCoordinator: _bridgeRemoteConfigCoordinator,
          isConnectedTo: isConnectedTo,
        );
      case RepositoryTransportKind.embeddedLocal:
        return _EmbeddedLocalRepositoryTransport(
          _syncClientService,
          remote: remote,
          path: path,
          isConnectedTo: isConnectedTo,
        );
    }
  }

  Future<void> connect(String remote, String path) async {
    await connectWithStoredConfig(remote, path);
  }

  /// Connects [remote]/[path] and returns a handle bound to it. Calls on the
  /// handle always reach this repository; this shared instance is switched
  /// by every screen's connect, so a call made on it after an `await` could
  /// reach another screen's repository.
  Future<FFIRepository> connectedHandle(
    String remote,
    String path, {
    String? serializedRemoteConfig,
  }) async {
    final transport = await _connectTransport(
      remote.trim(),
      path.trim(),
      serializedRemoteConfig: serializedRemoteConfig,
    );
    return FFIRepository._view(this, transport);
  }

  Future<void> connectWithStoredConfig(
    String remote,
    String path, {
    String? serializedRemoteConfig,
  }) async {
    await _connectTransport(
      remote.trim(),
      path.trim(),
      serializedRemoteConfig: serializedRemoteConfig,
    );
  }

  Future<_RepositoryTransport> _connectTransport(
    String normalizedRemote,
    String normalizedPath, {
    String? serializedRemoteConfig,
  }) async {
    final reusesCurrentConnection = isConnectedTo(
      normalizedRemote,
      normalizedPath,
    );
    final transport = _createTransport(normalizedRemote, normalizedPath);

    await transport.connect(serializedRemoteConfig: serializedRemoteConfig);

    if (reusesCurrentConnection && _transport != null) {
      return _transport!;
    }

    _setConnectedTransport(transport);
    return transport;
  }

  Future<void> initRepository(
    String remote,
    String path,
    String password,
  ) async {
    final normalizedRemote = remote.trim();
    final normalizedPath = path.trim();
    final transport = _createTransport(normalizedRemote, normalizedPath);
    await transport.initRepository(password);
    _setConnectedTransport(transport);
  }

  Future<List<String>> listSnapshots() async {
    return _requireConnectedTransport('listSnapshots').listSnapshots();
  }

  Future<void> prepareRepository(String password) async {
    final prepareKey =
        '${_connectedRemote ?? ''}|${_connectedPath ?? ''}|${password.trim()}';
    final inFlight = _prepareFuture;
    if (inFlight != null && _prepareKey == prepareKey) {
      _repoLog('prepareRepository joined in-flight key=$prepareKey');
      return inFlight;
    }

    late final Future<void> future;
    future =
        (() async {
          await _requireConnectedTransport('prepareRepository')
              .prepareRepository(password);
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
    final normalizedIds = List<String>.from(snapshotIDs);
    if (normalizedIds.isEmpty) {
      _repoLog('getSnapshotSummariesBatch empty elapsed=0ms');
      return const [];
    }
    return _requireConnectedTransport('getSnapshotSummariesBatch')
        .getSnapshotSummariesBatch(normalizedIds, password);
  }

  Future<Map<String, dynamic>> getSnapshot(
    String snapshotID,
    String password,
  ) async {
    return _requireConnectedTransport('getSnapshot')
        .getSnapshot(snapshotID, password);
  }

  Future<BrowserUploadSession> stageBrowserUploadSession(
    List<BrowserUploadFile> files,
  ) async {
    if (!AppRuntime.isStandaloneWeb) {
      throw const FfiException(
        'Browser upload sessions are only available in the standalone web build.',
        code: 'UNSUPPORTED_PLATFORM',
      );
    }

    if (files.isEmpty) {
      throw const FfiException(
        'Select at least one local file to upload.',
        code: 'INVALID_INPUT',
      );
    }

    final result = await FFIBridge.stageBackupUploadSession(
      files.map((file) => file.toMap()).toList(),
    );
    _require(result, 'stageBackupUploadSession');
    final data = result['data'] as Map<String, dynamic>? ?? result;
    return BrowserUploadSession.fromMap(data);
  }

  /// Returns snapshot data: `{snapshot_id, size, files}`.
  /// Throws [FfiException] on any backend error so callers don't have to
  /// inspect the returned map — every failure path is surfaced.
  Future<Map<String, dynamic>> backup(BackupRequest request) async {
    return _requireConnectedTransport('backup').backup(request);
  }

  Future<BackupProgress> getBackupProgress() async {
    return _requireConnectedTransport('getBackupProgress').getBackupProgress();
  }

  /// Stops the running backup; [backup] then throws an [FfiException] with
  /// [FfiException.isCancelled]. Returns false when no backup was running.
  Future<bool> cancelBackup() async {
    return await _transport?.cancelBackup() ?? false;
  }

  /// Stops running operations of [kind] (an [EngineOperation]): each stops
  /// at its next checkpoint, releases the repository lock and throws an
  /// [FfiException] with [FfiException.isCancelled]. Returns false when none
  /// was running.
  Future<bool> cancelOperation(String kind) async {
    return await _transport?.cancelOperation(kind) ?? false;
  }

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
    return _requireConnectedTransport('restore').restore(
      snapshotID,
      dest,
      password,
      overwrite: overwrite,
      dryRun: dryRun,
      delete: delete,
      confirmDelete: confirmDelete,
      sparse: sparse,
    );
  }

  Future<void> repairIndex(
    String password, {
    bool readAllPacks = false,
    bool confirm = false,
  }) async {
    return _requireConnectedTransport('repairIndex')
        .repairIndex(password, readAllPacks: readAllPacks, confirm: confirm);
  }

  /// `{layout: standard|legacy, upgrade_available: bool}`.
  Future<Map<String, dynamic>> repositoryLayout() {
    return _requireConnectedTransport('repositoryLayout').repositoryLayout();
  }

  /// Moves a legacy Syncter repository to the standard restic layout, so the
  /// restic CLI can open it. Older Syncter versions cannot open it afterwards.
  Future<Map<String, dynamic>> upgradeRepositoryLayout(String password) {
    return _requireConnectedTransport('upgradeRepositoryLayout')
        .upgradeRepositoryLayout(password);
  }

  Future<Map<String, dynamic>> upgradeRepositoryLayoutProgress() {
    return _requireConnectedTransport('upgradeRepositoryLayoutProgress')
        .upgradeRepositoryLayoutProgress();
  }

  Future<int> unlockRepository(
    String password, {
    bool removeAll = false,
    bool confirm = false,
  }) async {
    return _requireConnectedTransport('unlockRepository')
        .unlockRepository(password, removeAll: removeAll, confirm: confirm);
  }

  Future<void> cancelCopy() async {
    return _requireConnectedTransport('cancelCopy').cancelCopy();
  }

  Future<Map<String, dynamic>> rclonePublicShareLink({
    required String remote,
    required String path,
    required String localPath,
    int expireSeconds = 604800,
  }) async {
    return _requireConnectedTransport('rclonePublicShareLink')
        .rclonePublicShareLink(
          remote: remote,
          path: path,
          localPath: localPath,
          expireSeconds: expireSeconds,
        );
  }

  Future<Map<String, dynamic>> startWebDav(String password) async {
    return _requireConnectedTransport('startWebDav').startWebDav(password);
  }

  Future<void> stopWebDav() async {
    return _requireConnectedTransport('stopWebDav').stopWebDav();
  }

  Future<Map<String, dynamic>> repairSnapshots({
    required String password,
    List<String> snapshotIds = const [],
    bool dryRun = true,
    bool forget = false,
    bool confirm = false,
  }) async {
    return _requireConnectedTransport('repairSnapshots').repairSnapshots(
      password: password,
      snapshotIds: snapshotIds,
      dryRun: dryRun,
      forget: forget,
      confirm: confirm,
    );
  }

  Future<Map<String, dynamic>> copyProgress() async {
    return _requireConnectedTransport('copyProgress').copyProgress();
  }

  Future<Map<String, dynamic>> copySnapshots(
    SnapshotCopyRequest request,
  ) async {
    return _requireConnectedTransport('copySnapshots').copySnapshots(request);
  }

  Future<List<RepositoryKeyInfo>> listKeys(String password) async {
    return _requireConnectedTransport('listKeys').listKeys(password);
  }

  Future<String> addKey({
    required String password,
    required String newPassword,
    String username = '',
    String hostname = '',
  }) async {
    return _requireConnectedTransport('addKey').addKey(
      password: password,
      newPassword: newPassword,
      username: username,
      hostname: hostname,
    );
  }

  Future<void> removeKey({required String password, required String id}) async {
    return _requireConnectedTransport('removeKey')
        .removeKey(password: password, id: id);
  }

  Future<Map<String, dynamic>> check(
    String password, {
    bool readData = false,
  }) async {
    return _requireConnectedTransport('check')
        .check(password, readData: readData);
  }

  Future<void> prune(
    String password,
    String unusedPercent, {
    bool dryRun = false,
    bool repackCacheableOnly = false,
    bool repackUncompressed = false,
    int maxRepackBytes = 0,
    int smallPackBytes = 0,
  }) async {
    return _requireConnectedTransport('prune').prune(
      password,
      unusedPercent,
      dryRun: dryRun,
      repackCacheableOnly: repackCacheableOnly,
      repackUncompressed: repackUncompressed,
      maxRepackBytes: maxRepackBytes,
      smallPackBytes: smallPackBytes,
    );
  }

  Future<void> disconnect() async {
    final transport = _transport;
    if (transport != null) {
      await transport.disconnect();
      _clearConnection();
      return;
    }

    // Not bound to a repository: drop the native connection, but only once
    // calls running on it have finished.
    await _nativeConnection.exclusive(() async {
      final result = await FFIBridge.disconnect();
      _require(result, 'disconnect');
      return null;
    });
    _clearConnection();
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
    _bridgeRemoteConfigState.effectiveRemoteConfigs[remoteName] = serialized;
    _bridgeRemoteConfigState.registeredRemoteConfigs[remoteName] = serialized;
  }

  /// Lists entries in [browseDir] inside [snapshotID].
  /// Returns a tree ID plus a list of `{name, type, size, mtime}` maps.
  Future<DirectoryEntriesResult> listDir(
    String snapshotID,
    String browseDir,
    String password,
  ) async {
    return _requireConnectedTransport('listDir')
        .listDir(snapshotID, browseDir, password);
  }

  /// Extracts [filePath] from [snapshotID] to a temp location and returns the
  /// local filesystem path to the extracted file.
  Future<String> extractFile(
    String snapshotID,
    String filePath,
    String password,
  ) async {
    return _requireConnectedTransport('extractFile')
        .extractFile(snapshotID, filePath, password);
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
    return _requireConnectedTransport('diffSnapshots').diffSnapshots(
      snapshotId1: snapshotId1,
      snapshotId2: snapshotId2,
      password: password,
    );
  }

  /// Forget (delete) specific snapshots by their IDs.
  Future<List<String>> forgetSnapshots({
    required List<String> snapshotIds,
    required String password,
  }) async {
    return _requireConnectedTransport('forgetSnapshots')
        .forgetSnapshots(snapshotIds: snapshotIds, password: password);
  }

  /// Forget snapshots according to a retention policy.
  /// Returns `{groups, removed, dry_run}`.
  Future<Map<String, dynamic>> forgetByPolicy({
    required String password,
    required Map<String, dynamic> policy,
    Map<String, bool>? groupBy,
    bool dryRun = false,
  }) async {
    return _requireConnectedTransport('forgetByPolicy').forgetByPolicy(
      password: password,
      policy: policy,
      groupBy: groupBy,
      dryRun: dryRun,
    );
  }

  /// Rewrite a snapshot by excluding the given paths. Returns `{new_snapshot_id,
  /// excluded_paths, snapshot_size: {file_count, file_size}}`.
  Future<Map<String, dynamic>> rewriteSnapshot({
    required String snapshotId,
    required List<String> excludePaths,
    required String password,
  }) async {
    return _requireConnectedTransport('rewriteSnapshot').rewriteSnapshot(
      snapshotId: snapshotId,
      excludePaths: excludePaths,
      password: password,
    );
  }

  /// Extract a single file with progress tracking (restorer-based).
  Future<String> extractFileWithProgress({
    required String snapshotId,
    required String filePath,
    required String password,
    String? parentTreeId,
  }) async {
    return _requireConnectedTransport('extractFileWithProgress')
        .extractFileWithProgress(
          snapshotId: snapshotId,
          filePath: filePath,
          password: password,
          parentTreeId: parentTreeId,
        );
  }

  /// Poll the current extract/restore progress.
  Future<Map<String, dynamic>> getExtractProgress() async {
    return _requireConnectedTransport('getExtractProgress')
        .getExtractProgress();
  }

  /// Extract multiple files/folders to a destination path.
  Future<Map<String, dynamic>> extractSelection({
    required String snapshotId,
    required List<String> paths,
    required String password,
    String? destPath,
  }) async {
    return _requireConnectedTransport('extractSelection').extractSelection(
      snapshotId: snapshotId,
      paths: paths,
      password: password,
      destPath: destPath,
    );
  }

  Future<Map<String, dynamic>> extractSnapshotArchive({
    required String snapshotId,
    required String password,
  }) async {
    return _requireConnectedTransport('extractSnapshotArchive')
        .extractSnapshotArchive(snapshotId: snapshotId, password: password);
  }

  Future<Map<String, dynamic>> restoreSnapshotToDirectory({
    required String snapshotId,
    required String password,
    required String directoryHandleToken,
    String? destPath,
  }) async {
    return _requireConnectedTransport('restoreSnapshotToDirectory')
        .restoreSnapshotToDirectory(
          snapshotId: snapshotId,
          password: password,
          directoryHandleToken: directoryHandleToken,
          destPath: destPath,
        );
  }

  Future<Map<String, dynamic>> exportSnapshotArchive({
    required String snapshotId,
    required String password,
    required String outputPath,
  }) async {
    return _requireConnectedTransport('exportSnapshotArchive')
        .exportSnapshotArchive(
          snapshotId: snapshotId,
          password: password,
          outputPath: outputPath,
        );
  }

  Future<Map<String, dynamic>> getRepoStats(String password) async {
    return _requireConnectedTransport('getRepoStats').getRepoStats(password);
  }
}

@Riverpod(keepAlive: true)
FFIRepository ffiRepository(Ref ref) {
  return FFIRepository(
    ref.watch(oAuthServiceProvider),
    ref.watch(repositoryConfigServiceProvider),
    ref.watch(syncClientServiceProvider),
  );
}
