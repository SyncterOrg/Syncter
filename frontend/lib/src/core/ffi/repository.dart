import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugPrint, defaultTargetPlatform, kDebugMode, kIsWeb;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../ignore/exclude_rules.dart';
import '../ignore/ignore_problem.dart';
import '../platform/app_runtime.dart';
import 'bridge_platform.dart';
import 'connection_lock.dart';
import 'repository_target.dart';
import 'storage_login.dart';
import 'transfer_journal.dart';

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

/// [values] without blank ones and doubles, trimmed.
List<String> _normalizeStringList(Iterable<String> values) =>
    _distinct(values.map((value) => value.trim()));

/// [values] without blank ones and doubles. For paths: a folder name may start
/// or end with a space.
List<String> _distinct(Iterable<String> values) {
  final seen = <String>{};
  final result = <String>[];
  for (final value in values) {
    if (value.trim().isEmpty || !seen.add(value)) continue;
    result.add(value);
  }
  return result;
}

class BackupRequest {
  final List<String> sources;
  final String backupId;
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

  /// Owner recorded on the running engine backup, for job-scoped progress
  /// and cancel.
  final String jobId;

  /// Files the app already knows it could not prepare (for example iCloud
  /// downloads that failed on iOS). The engine merges them into its skipped
  /// report and never backs them up.
  final List<BackupPathIssue> preSkipped;

  /// Saved Never back up rules and ask-once answers of the backup.
  final ExcludeRules excludeRules;

  const BackupRequest({
    required this.sources,
    required this.backupId,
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
    this.jobId = '',
    this.preSkipped = const [],
    this.excludeRules = const ExcludeRules.empty(),
  });

  BackupRequest copyWith({
    List<String>? sources,
    String? backupId,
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
    String? jobId,
    List<BackupPathIssue>? preSkipped,
    ExcludeRules? excludeRules,
  }) => BackupRequest(
    sources: sources ?? this.sources,
    backupId: backupId ?? this.backupId,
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
    jobId: jobId ?? this.jobId,
    preSkipped: preSkipped ?? this.preSkipped,
    excludeRules: excludeRules ?? this.excludeRules,
  );

  /// Inverse of [toMap]; missing keys take the constructor defaults.
  factory BackupRequest.fromMap(Map<String, dynamic> map) {
    List<String> list(String key) =>
        (map[key] as List? ?? const []).map((v) => '$v').toList();
    return BackupRequest(
      sources: list('sources'),
      backupId: (map['backupId'] as String?) ?? '',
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
      jobId: (map['job_id'] as String?) ?? '',
      preSkipped: (map['pre_skipped'] as List? ?? const [])
          .map(BackupPathIssue.fromMap)
          .toList(growable: false),
      excludeRules: ExcludeRules.fromJson(map['exclude_rules']),
    );
  }

  Map<String, dynamic> toMap() => {
    'sources': _distinct(sources),
    'backupId': backupId.trim(),
    'tags': _normalizeStringList(tags),
    'include_patterns': _normalizeStringList(includePatterns),
    'exclude_patterns': _normalizeStringList(excludePatterns),
    'exclude_paths': _distinct(excludePaths),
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
    if (jobId.trim().isNotEmpty) 'job_id': jobId.trim(),
    if (preSkipped.isNotEmpty)
      'pre_skipped': preSkipped.map((issue) => issue.toJson()).toList(),
    'exclude_rules': excludeRules.toJson(),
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
    'relativePath': relativePath,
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

  /// The job that owns the engine backup, or empty when unowned.
  final String jobId;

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
    this.jobId = '',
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
      jobId: (map['job_id'] as String?)?.trim() ?? '',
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
    String? jobId,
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
    jobId: jobId ?? this.jobId,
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
/// A path the engine could not read or skipped, with a stable reason.
class BackupPathIssue {
  final String path;
  final String reason;

  /// What a chosen link points to; null when that does not exist.
  final String? target;

  const BackupPathIssue({
    required this.path,
    required this.reason,
    this.target,
  });

  factory BackupPathIssue.fromMap(Object? raw) {
    if (raw is! Map) return const BackupPathIssue(path: '', reason: 'other');
    final reason = (raw['reason'] ?? 'other').toString().trim();
    return BackupPathIssue(
      path: (raw['path'] ?? '').toString(),
      reason: reason.isEmpty ? 'other' : reason,
      target: raw['target'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {'path': path, 'reason': reason};
}

/// Typed result of a backup. [data] keeps the raw engine payload for the
/// snapshot tree and other existing fields.
class BackupResult {
  final Map<String, dynamic> data;
  final String? snapshotId;
  final bool snapshotSkipped;
  final bool dryRun;
  final int skippedCount;
  final List<BackupPathIssue> skipped;
  final List<String> emptySources;
  final bool allExcluded;
  final List<IgnoreProblem> ignoreProblems;

  /// Exact number of ignore-file problems when the engine capped
  /// [ignoreProblems] at 200; null when the list is complete.
  final int? ignoreProblemsCount;

  const BackupResult({
    required this.data,
    this.snapshotId,
    this.snapshotSkipped = false,
    this.dryRun = false,
    this.skippedCount = 0,
    this.skipped = const [],
    this.emptySources = const [],
    this.allExcluded = false,
    this.ignoreProblems = const [],
    this.ignoreProblemsCount,
  });

  factory BackupResult.fromData(Map<String, dynamic> data) {
    final rawSkipped = data['skipped'];
    final skipped = rawSkipped is List
        ? rawSkipped.map(BackupPathIssue.fromMap).toList(growable: false)
        : const <BackupPathIssue>[];
    final countRaw = data['skipped_count'];
    final skippedCount = countRaw is num
        ? countRaw.toInt()
        : int.tryParse('${countRaw ?? ''}') ?? skipped.length;
    final rawEmpty = data['empty_sources'];
    final emptySources = rawEmpty is List
        ? rawEmpty.map((e) => e.toString()).toList(growable: false)
        : const <String>[];
    final snapshotId = data['snapshot_id'];
    final problemsCountRaw = data['ignore_problems_count'];
    return BackupResult(
      data: data,
      snapshotId: snapshotId is String && snapshotId.isNotEmpty
          ? snapshotId
          : null,
      snapshotSkipped: data['snapshot_skipped'] == true,
      dryRun: data['dry_run'] == true,
      skippedCount: skippedCount,
      skipped: skipped,
      emptySources: emptySources,
      allExcluded: data['all_excluded'] == true,
      ignoreProblems: IgnoreProblem.listFromJson(data['ignore_problems']),
      ignoreProblemsCount: problemsCountRaw is num
          ? problemsCountRaw.toInt()
          : null,
    );
  }

  bool get hasSkippedFiles => skippedCount > 0;
}

class FfiException implements Exception {
  final String message;
  final String? code;
  final int? exitCode;

  /// The engine judged the failure temporary (network drop, busy or
  /// unplugged repository): worth retrying on its own with backoff.
  final bool retryable;

  /// Engine data that belonged to the failed response, such as the unreadable
  /// sources of a stopped backup.
  final Map<String, dynamic>? data;

  const FfiException(
    this.message, {
    this.code,
    this.exitCode,
    this.retryable = false,
    this.data,
  });

  /// Chosen sources that could not be read (`SOURCE_UNREADABLE`).
  List<BackupPathIssue> get unreadable {
    final raw = data?['unreadable'];
    if (raw is! List) return const [];
    return raw.map(BackupPathIssue.fromMap).toList(growable: false);
  }

  /// Files existed but filters excluded every one (`all_excluded`).
  bool get allExcluded => data?['all_excluded'] == true;

  /// Chosen folders that are empty (`SOURCE_EMPTY`).
  List<String> get emptySources {
    final raw = data?['empty_sources'];
    if (raw is! List) return const [];
    return raw.map((entry) => entry.toString()).toList(growable: false);
  }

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
  static const copy = 'copy';
  static const diff = 'diff';
  static const stats = 'stats';
  static const unlock = 'unlock';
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

/// Go's words for a private or link-local address without a route, and for a
/// .local name nobody answered: "dial tcp 192.168.1.10:22: connect: no route to
/// host", "lookup nas.local: no such host".
final _localAddressUnreachable = RegExp(
  r'(?<![\w.])(?:10(?:\.\d+){3}'
  r'|(?:192\.168|169\.254|172\.(?:1[6-9]|2\d|3[01]))(?:\.\d+){2}'
  r'|\[f(?:e[89ab]|[cd][0-9a-f])[0-9a-f]:[^\]\s]*\]'
  r'|[\w-]+(?:\.[\w-]+)*\.local\.?)'
  r':\d+: connect: no route to host'
  r'|lookup [\w.-]+\.local\.?(?: on \S+)?: no such host',
  caseSensitive: false,
);

/// iOS answers so when Local Network is off for the app, and also when the
/// server is switched off. The text of the code names both.
bool looksLikeLocalNetworkDenied(String? message) =>
    message != null &&
    !kIsWeb &&
    defaultTargetPlatform == TargetPlatform.iOS &&
    _localAddressUnreachable.hasMatch(message);

String? _normalizedFfiErrorCode(String? code, String? message) {
  if (code == 'REMOTE_AUTH_EXPIRED' ||
      code == 'LOGIN_NOT_FOUND' ||
      _looksLikeExpiredRemoteAuth(message)) {
    return 'REMOTE_AUTH_EXPIRED';
  }
  if (code != 'CANCELLED' && looksLikeLocalNetworkDenied(message)) {
    return 'LOCAL_NETWORK_DENIED';
  }
  return code;
}

void _require(
  Map<String, dynamic> result,
  String context, {
  bool allowSkippedSourceData = false,
}) {
  final hasExitCode = result.containsKey('exit_code');
  final exitCode = _parseExitCode(result['exit_code']);
  final hasMalformedExitCode = hasExitCode && exitCode == null;
  final hasKnownExitCode = exitCode != null && ResticExitCode.isKnown(exitCode);
  // A restore that could not write every file still ran to its end. Its data
  // names the missing files, and the screens read them from there.
  final savedWithSkippedFiles =
      result['success'] == true &&
      (result['code'] == 'INCOMPLETE_RESTORE' ||
          (allowSkippedSourceData &&
              (result['code'] == 'INCOMPLETE_SOURCE_DATA' ||
                  exitCode == ResticExitCode.incompleteSourceData)));
  final exitCodeIndicatesFailure =
      hasExitCode &&
      !savedWithSkippedFiles &&
      (hasMalformedExitCode ||
          !hasKnownExitCode ||
          exitCode != ResticExitCode.success);

  if (result['success'] != true || exitCodeIndicatesFailure) {
    final rawMessage = (result['error'] as String?)?.trim();
    final code = _normalizedFfiErrorCode(result['code'] as String?, rawMessage);
    final message = code == 'REMOTE_AUTH_EXPIRED'
        ? (result['code'] == 'LOGIN_NOT_FOUND'
              ? 'Sign in to this storage again.'
              : 'Cloud authentication expired. Reconnect the cloud account and try again.')
        : rawMessage?.isNotEmpty == true
        ? rawMessage!
        : hasMalformedExitCode
        ? '$context failed (unexpected restic exit code: ${result['exit_code']})'
        : exitCode != null
        ? '$context failed with restic exit code $exitCode'
        : '$context failed (unknown error)';
    final rawData = result['data'];
    throw FfiException(
      message,
      code: code,
      exitCode: exitCode,
      retryable: result['retryable'] == true,
      data: rawData is Map ? Map<String, dynamic>.from(rawData) : null,
    );
  }
}

void _repoLog(String message) {
  if (!kDebugMode) return;
  debugPrint('[FFIRepository] $message');
}

/// Where another device's backup is stored, from the engine's key store.
class OpenedBackup {
  const OpenedBackup({
    required this.remote,
    required this.path,
    required this.thisDevice,
  });

  /// The rclone remote name the engine connects through.
  final String remote;

  /// The folder on that remote that holds the backup.
  final String path;
  final bool thisDevice;
}

class DirectoryEntriesResult {
  final String? treeId;
  final List<Map<String, dynamic>> entries;

  const DirectoryEntriesResult({required this.entries, this.treeId});
}

class SnapshotCopyRequest {
  const SnapshotCopyRequest({
    required this.sourceRemote,
    required this.sourcePath,
    required this.sourceBackupId,
    required this.destinationRemote,
    required this.destinationPath,
    required this.destinationBackupId,
    this.snapshotIds = const [],
    this.host = '',
    this.path = '',
    this.tags = const [],
  });

  final String sourceRemote;
  final String sourcePath;
  final String sourceBackupId;
  final String destinationRemote;
  final String destinationPath;
  final String destinationBackupId;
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
  FFIRepository() : _loginRegistry = _RemoteLoginRegistry();

  FFIRepository._view(FFIRepository root, _RepositoryTransport transport)
    : _loginRegistry = root._loginRegistry {
    _setConnectedTransport(transport);
  }

  final _RemoteLoginRegistry _loginRegistry;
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
    return _BridgeRepositoryTransport(
      remote: remote,
      path: path,
      loginRegistry: _loginRegistry,
      isConnectedTo: isConnectedTo,
    );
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
    // Taken before the wait: another connect may replace the field meanwhile.
    final current = isConnectedTo(normalizedRemote, normalizedPath)
        ? _transport
        : null;
    final transport = _createTransport(normalizedRemote, normalizedPath);

    await transport.connect(serializedRemoteConfig: serializedRemoteConfig);

    if (current != null) return current;

    _setConnectedTransport(transport);
    return transport;
  }

  Future<void> initRepository(
    String remote,
    String path,
    String backupId,
  ) async {
    final normalizedRemote = remote.trim();
    final normalizedPath = path.trim();
    final transport = _createTransport(normalizedRemote, normalizedPath);
    await transport.initRepository(backupId);
    _setConnectedTransport(transport);
  }

  Future<List<String>> listSnapshots() async {
    return _requireConnectedTransport('listSnapshots').listSnapshots();
  }

  Future<void> prepareRepository(String backupId) async {
    final prepareKey =
        '${_connectedRemote ?? ''}|${_connectedPath ?? ''}|${backupId.trim()}';
    final inFlight = _prepareFuture;
    if (inFlight != null && _prepareKey == prepareKey) {
      _repoLog('prepareRepository joined in-flight key=$prepareKey');
      return inFlight;
    }

    late final Future<void> future;
    future =
        (() async {
          await _requireConnectedTransport('prepareRepository')
              .prepareRepository(backupId);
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
    String backupId,
  ) async {
    final normalizedIds = List<String>.from(snapshotIDs);
    if (normalizedIds.isEmpty) {
      _repoLog('getSnapshotSummariesBatch empty elapsed=0ms');
      return const [];
    }
    return _requireConnectedTransport('getSnapshotSummariesBatch')
        .getSnapshotSummariesBatch(normalizedIds, backupId);
  }

  Future<Map<String, dynamic>> getSnapshot(
    String snapshotID,
    String backupId,
  ) async {
    return _requireConnectedTransport('getSnapshot')
        .getSnapshot(snapshotID, backupId);
  }

  Future<BrowserUploadSession> stageBrowserUploadSession(
    List<BrowserUploadFile> files,
  ) async {
    if (!AppRuntime.isWeb) {
      throw const FfiException(
        'Browser upload sessions are only available in the web app.',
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
  Future<BackupResult> backup(BackupRequest request) async {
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

  TransferRequest _journalBegin(
    String kind, {
    String snapshotId = '',
    String destPath = '',
    List<String> paths = const [],
    String directoryHandleToken = '',
    String outputPath = '',
    String overwrite = 'if-changed',
    bool dryRun = false,
    bool delete = false,
    bool confirmDelete = false,
    bool sparse = false,
  }) {
    return TransferJournal.begin(
      kind: kind,
      remote: _connectedRemote ?? '',
      path: _connectedPath ?? '',
      snapshotId: snapshotId,
      destPath: destPath,
      paths: paths,
      directoryHandleToken: directoryHandleToken,
      outputPath: outputPath,
      overwrite: overwrite,
      dryRun: dryRun,
      delete: delete,
      confirmDelete: confirmDelete,
      sparse: sparse,
    );
  }

  void _journalFinish(String id, Object? error) {
    if (error is FfiException && error.isCancelled) {
      // Leave the entry for the pause controller to read and persist.
      return;
    }
    TransferJournal.remove(id);
  }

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
    final entry = _journalBegin(
      TransferKinds.restore,
      snapshotId: snapshotID,
      destPath: dest,
      paths: includePaths,
      overwrite: overwrite,
      dryRun: dryRun,
      delete: delete,
      confirmDelete: confirmDelete,
      sparse: sparse,
    );
    Object? failure;
    try {
      return await _requireConnectedTransport('restore').restore(
        snapshotID,
        dest,
        backupId,
        overwrite: overwrite,
        dryRun: dryRun,
        delete: delete,
        confirmDelete: confirmDelete,
        sparse: sparse,
        includePaths: includePaths,
        resumeFile: resumeFile,
      );
    } catch (error) {
      failure = error;
      rethrow;
    } finally {
      _journalFinish(entry.id, failure);
    }
  }

  Future<void> repairIndex(
    String backupId, {
    bool readAllPacks = false,
    bool confirm = false,
  }) async {
    return _requireConnectedTransport('repairIndex')
        .repairIndex(backupId, readAllPacks: readAllPacks, confirm: confirm);
  }

  Future<int> unlockRepository(
    String backupId, {
    bool removeAll = false,
    bool confirm = false,
  }) async {
    return _requireConnectedTransport('unlockRepository')
        .unlockRepository(backupId, removeAll: removeAll, confirm: confirm);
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

  Future<Map<String, dynamic>> startWebDav(String backupId) async {
    return _requireConnectedTransport('startWebDav').startWebDav(backupId);
  }

  Future<void> stopWebDav() async {
    return _requireConnectedTransport('stopWebDav').stopWebDav();
  }

  Future<Map<String, dynamic>> repairSnapshots({
    required String backupId,
    List<String> snapshotIds = const [],
    bool dryRun = true,
    bool forget = false,
    bool confirm = false,
  }) async {
    return _requireConnectedTransport('repairSnapshots').repairSnapshots(
      backupId: backupId,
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

  Future<List<RepositoryKeyInfo>> listKeys(String backupId) async {
    return _requireConnectedTransport('listKeys').listKeys(backupId);
  }

  Future<String> addKey({
    required String backupId,
    required String newPassword,
    String username = '',
    String hostname = '',
  }) async {
    return _requireConnectedTransport('addKey').addKey(
      backupId: backupId,
      newPassword: newPassword,
      username: username,
      hostname: hostname,
    );
  }

  Future<void> removeKey({required String backupId, required String id}) async {
    return _requireConnectedTransport('removeKey')
        .removeKey(backupId: backupId, id: id);
  }

  Future<Map<String, dynamic>> check(
    String backupId, {
    bool readData = false,
  }) async {
    return _requireConnectedTransport('check')
        .check(backupId, readData: readData);
  }

  Future<void> prune(
    String backupId,
    String unusedPercent, {
    bool dryRun = false,
    bool repackCacheableOnly = false,
    bool repackUncompressed = false,
    int maxRepackBytes = 0,
    int smallPackBytes = 0,
  }) async {
    return _requireConnectedTransport('prune').prune(
      backupId,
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

  /// Drops a storage login that was registered but never used by a backup.
  /// A login a backup still uses is kept and is not an error.
  Future<void> forgetStorageLogin(String token) async {
    final result = await FFIBridge.keyStoreForgetLogin(token);
    if (result['success'] == true || result['code'] == 'LOGIN_IN_USE') return;
    _require(result, 'KeyStoreForgetLogin');
  }

  /// Stores the access key of an existing backup, typed once by the person.
  /// Later calls name the backup by [backupId] only.
  Future<void> connectBackupKey({
    required String backupId,
    required String password,
    String workspaceId = '',
  }) async {
    final result = await FFIBridge.keyStoreConnectBackup(
      backupId,
      password,
      workspaceId: workspaceId,
    );
    _require(result, 'connectBackupKey');
  }

  /// Stores the access key of an existing backup, derived from its recovery
  /// key. Later calls name the backup by [backupId] only.
  Future<void> connectBackupWithRecoveryKey({
    required String backupId,
    required String recoveryKey,
    required String remote,
    required String path,
    String workspaceId = '',
  }) async {
    final result = await FFIBridge.keyStoreConnectWithRecoveryKey(
      backupId: backupId,
      recoveryKey: recoveryKey,
      remote: remote,
      path: path,
      workspaceId: workspaceId,
    );
    _require(result, 'connectBackupWithRecoveryKey');
  }

  /// Where another device's backup is kept. Throws [FfiException] with
  /// `BACKUP_ON_OTHER_DEVICE` when that device holds it on its own disk.
  Future<OpenedBackup> openBackup(String backupId) async {
    final result = await FFIBridge.keyStoreOpenBackup(backupId);
    _require(result, 'KeyStoreOpenBackup');
    final data = _resultDataMap(result);
    return OpenedBackup(
      remote: data['remote']?.toString() ?? '',
      path: data['path']?.toString() ?? '',
      thisDevice: data['thisDevice'] == true,
    );
  }

  /// Stores [config] as the login of [remoteName] in the engine's key store and
  /// registers the remote. Returns the row JSON to keep for it: the login token
  /// and the non-secret fields. The secrets stay in the engine. [reconnect]
  /// replaces the login a connection has; never set it for a new connection.
  Future<String> registerRemote(
    String remoteName,
    Map<String, String> config, {
    String workspaceId = '',
    bool reconnect = false,
  }) async {
    final result = await FFIBridge.registerRemote(
      remoteName,
      config,
      workspaceId: workspaceId,
      reconnect: reconnect,
    );
    _require(result, 'KeyStoreRegisterLogin');
    final token = _resultDataMap(result)['token']?.toString().trim() ?? '';
    if (token.isEmpty) {
      throw const FfiException(
        'The login could not be saved. Try again.',
        code: 'LOGIN_NOT_SAVED',
      );
    }
    _loginRegistry.markRegistered(remoteName);
    final display = await loginDisplay(token);
    return storedLoginConfigJson(token: token, display: display);
  }

  /// Registers [remoteName] from the login the engine already holds for it.
  /// No secret is sent.
  Future<void> registerRemoteFromLogin(
    String remoteName, {
    String workspaceId = '',
  }) async {
    final result = await FFIBridge.registerRemoteByLogin(
      remoteName,
      workspaceId: workspaceId,
    );
    _require(result, 'RcloneRegisterRemoteByLogin');
    _loginRegistry.markRegistered(remoteName);
  }

  /// The non-secret fields of the login under [token].
  Future<Map<String, String>> loginDisplay(String token) async {
    final result = await FFIBridge.keyStoreLoginDisplay(token);
    _require(result, 'KeyStoreLoginDisplay');
    final login = _resultDataMap(result)['login'];
    if (login is! Map) return const {};
    return {
      for (final entry in login.entries)
        if (entry.value != null) '${entry.key}': '${entry.value}',
    };
  }

  /// The own app saved for a storage [provider], by a shortened client ID that is
  /// empty without one. With [login] it looks in that login's workspace, and
  /// `used` says whether the login was made with an own app.
  Future<({String clientId, String workspaceId, bool used})> ownStorageApp(
    String provider, {
    String workspaceId = '',
    String? login,
  }) async {
    final result = await FFIBridge.accountCall('StorageOwnApp', {
      'provider': provider,
      'workspaceId': workspaceId,
      'login': ?login,
    });
    _require(result, 'StorageOwnApp');
    final data = _resultDataMap(result);
    return (
      clientId: data['clientId']?.toString() ?? '',
      workspaceId: data['workspaceId']?.toString() ?? '',
      used: data['used'] == true,
    );
  }

  /// Starts a browser sign-in with an own app, straight at the [provider]. A
  /// typed [clientId] is kept for next time; without one the saved app is used.
  Future<({String url, String state, String verifier})> startOwnAppSignIn({
    required String provider,
    required String redirectUri,
    required String workspaceId,
    String clientId = '',
    String clientSecret = '',
  }) async {
    final result = await FFIBridge.accountCall('StorageOwnAppStart', {
      'provider': provider,
      'redirectUri': redirectUri,
      'workspaceId': workspaceId,
      'clientId': clientId,
      'clientSecret': clientSecret,
    });
    _require(result, 'StorageOwnAppStart');
    final data = _resultDataMap(result);
    return (
      url: data['authorizationUrl']?.toString() ?? '',
      state: data['state']?.toString() ?? '',
      verifier: data['verifier']?.toString() ?? '',
    );
  }

  /// The tokens for the [code] that the provider sent back, with the `app`
  /// fields a login keeps to be renewed.
  Future<Map<String, dynamic>> finishOwnAppSignIn({
    required String provider,
    required String redirectUri,
    required String workspaceId,
    required String code,
    required String verifier,
  }) async {
    final result = await FFIBridge.accountCall('StorageOwnAppFinish', {
      'provider': provider,
      'redirectUri': redirectUri,
      'workspaceId': workspaceId,
      'code': code,
      'verifier': verifier,
    });
    _require(result, 'StorageOwnAppFinish');
    return _resultDataMap(result);
  }

  /// Sends the changed fields of the login under [token]. A field left out
  /// keeps its stored secret.
  Future<void> updateLogin(String token, Map<String, String> changed) async {
    final result = await FFIBridge.keyStoreLoginUpdate(token, changed);
    _require(result, 'KeyStoreLoginUpdate');
  }

  /// Writes the settings of backup [backupId] (name, folders, schedule,
  /// retention, excludes, storage reference). The engine keeps the last run.
  Future<void> putBackupSettings(
    String backupId,
    Map<String, dynamic> settings,
  ) async {
    final result = await FFIBridge.keyStoreBackupSettingsPut(
      backupId,
      settings,
    );
    _require(result, 'KeyStoreBackupSettingsPut');
  }

  /// Removes the settings of [backupId]. Its access key stays unless
  /// [forgetKey] is true, which the app sets only when the backup's storage
  /// data was deleted too.
  Future<void> deleteBackupSettings(
    String backupId, {
    required bool forgetKey,
  }) async {
    final result = await FFIBridge.keyStoreBackupSettingsDelete(
      backupId,
      forgetKey: forgetKey,
    );
    _require(result, 'KeyStoreBackupSettingsDelete');
  }

  /// Backups with settings: this device's and other devices' (`thisDevice`).
  Future<List<Map<String, dynamic>>> listBackupSettings() async {
    final result = await FFIBridge.keyStoreBackupsList();
    _require(result, 'KeyStoreBackupsList');
    final rows = _resultDataMap(result)['backups'];
    if (rows is! List) return const [];
    return [
      for (final row in rows)
        if (row is Map) Map<String, dynamic>.from(row),
    ];
  }

  /// Lists entries in [browseDir] inside [snapshotID].
  /// Returns a tree ID plus a list of `{name, type, size, mtime}` maps.
  Future<DirectoryEntriesResult> listDir(
    String snapshotID,
    String browseDir,
    String backupId,
  ) async {
    return _requireConnectedTransport('listDir')
        .listDir(snapshotID, browseDir, backupId);
  }

  /// Extracts [filePath] from [snapshotID] to a temp location and returns the
  /// local filesystem path to the extracted file.
  Future<String> extractFile(
    String snapshotID,
    String filePath,
    String backupId,
  ) async {
    return _requireConnectedTransport('extractFile')
        .extractFile(snapshotID, filePath, backupId);
  }

  // ========================================================================
  // NEW: Diff, Forget, Rewrite, Extract with progress
  // ========================================================================

  /// Computes the diff between two snapshots. Returns a map with `changes`
  /// (list of `{path, modifier}`) and `stats` (`{changed_files, added, removed}`).
  Future<Map<String, dynamic>> diffSnapshots({
    required String snapshotId1,
    required String snapshotId2,
    required String backupId,
  }) async {
    return _requireConnectedTransport('diffSnapshots').diffSnapshots(
      snapshotId1: snapshotId1,
      snapshotId2: snapshotId2,
      backupId: backupId,
    );
  }

  /// Forget (delete) specific snapshots by their IDs.
  Future<List<String>> forgetSnapshots({
    required List<String> snapshotIds,
    required String backupId,
  }) async {
    return _requireConnectedTransport('forgetSnapshots')
        .forgetSnapshots(snapshotIds: snapshotIds, backupId: backupId);
  }

  /// Forget snapshots according to a retention policy. With a [filter]
  /// (`{"host": …, "paths": […]}`) only versions of exactly that host and
  /// those paths are looked at.
  /// Returns `{groups, removed, dry_run}`.
  Future<Map<String, dynamic>> forgetByPolicy({
    required String backupId,
    required Map<String, dynamic> policy,
    Map<String, bool>? groupBy,
    Map<String, dynamic>? filter,
    bool dryRun = false,
  }) async {
    return _requireConnectedTransport('forgetByPolicy').forgetByPolicy(
      backupId: backupId,
      policy: policy,
      groupBy: groupBy,
      filter: filter,
      dryRun: dryRun,
    );
  }

  /// Rewrite a snapshot by excluding the given paths. Returns `{new_snapshot_id,
  /// excluded_paths, snapshot_size: {file_count, file_size}}`.
  Future<Map<String, dynamic>> rewriteSnapshot({
    required String snapshotId,
    required List<String> excludePaths,
    required String backupId,
  }) async {
    return _requireConnectedTransport('rewriteSnapshot').rewriteSnapshot(
      snapshotId: snapshotId,
      excludePaths: excludePaths,
      backupId: backupId,
    );
  }

  /// Extract a single file with progress tracking (restorer-based).
  Future<String> extractFileWithProgress({
    required String snapshotId,
    required String filePath,
    required String backupId,
    String? parentTreeId,
  }) async {
    return _requireConnectedTransport('extractFileWithProgress')
        .extractFileWithProgress(
          snapshotId: snapshotId,
          filePath: filePath,
          backupId: backupId,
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
    required String backupId,
    String? destPath,
  }) async {
    final entry = _journalBegin(
      TransferKinds.extractSelection,
      snapshotId: snapshotId,
      paths: paths,
      destPath: destPath ?? '',
    );
    Object? failure;
    try {
      return await _requireConnectedTransport('extractSelection')
          .extractSelection(
            snapshotId: snapshotId,
            paths: paths,
            backupId: backupId,
            destPath: destPath,
          );
    } catch (error) {
      failure = error;
      rethrow;
    } finally {
      _journalFinish(entry.id, failure);
    }
  }

  Future<Map<String, dynamic>> extractSnapshotArchive({
    required String snapshotId,
    required String backupId,
  }) async {
    final entry = _journalBegin(
      TransferKinds.downloadArchive,
      snapshotId: snapshotId,
    );
    Object? failure;
    try {
      return await _requireConnectedTransport('extractSnapshotArchive')
          .extractSnapshotArchive(snapshotId: snapshotId, backupId: backupId);
    } catch (error) {
      failure = error;
      rethrow;
    } finally {
      _journalFinish(entry.id, failure);
    }
  }

  Future<Map<String, dynamic>> restoreSnapshotToDirectory({
    required String snapshotId,
    required String backupId,
    required String directoryHandleToken,
    String? destPath,
  }) async {
    final entry = _journalBegin(
      TransferKinds.restoreToDirectory,
      snapshotId: snapshotId,
      destPath: destPath ?? '',
      directoryHandleToken: directoryHandleToken,
    );
    Object? failure;
    try {
      return await _requireConnectedTransport('restoreSnapshotToDirectory')
          .restoreSnapshotToDirectory(
            snapshotId: snapshotId,
            backupId: backupId,
            directoryHandleToken: directoryHandleToken,
            destPath: destPath,
          );
    } catch (error) {
      failure = error;
      rethrow;
    } finally {
      _journalFinish(entry.id, failure);
    }
  }

  Future<Map<String, dynamic>> exportSnapshotArchive({
    required String snapshotId,
    required String backupId,
    required String outputPath,
  }) async {
    final entry = _journalBegin(
      TransferKinds.exportArchive,
      snapshotId: snapshotId,
      outputPath: outputPath,
    );
    Object? failure;
    try {
      return await _requireConnectedTransport('exportSnapshotArchive')
          .exportSnapshotArchive(
            snapshotId: snapshotId,
            backupId: backupId,
            outputPath: outputPath,
          );
    } catch (error) {
      failure = error;
      rethrow;
    } finally {
      _journalFinish(entry.id, failure);
    }
  }

  Future<Map<String, dynamic>> getRepoStats(String backupId) async {
    return _requireConnectedTransport('getRepoStats').getRepoStats(backupId);
  }
}

@Riverpod(keepAlive: true)
FFIRepository ffiRepository(Ref ref) {
  return FFIRepository();
}
