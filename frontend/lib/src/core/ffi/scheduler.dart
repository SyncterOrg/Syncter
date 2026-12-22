import 'package:flutter/foundation.dart';

/// Machine error codes returned by the scheduler FFI and the Dart transport.
abstract final class SchedulerErrorCodes {
  static const invalidInput = 'INVALID_INPUT';
  static const internal = 'INTERNAL';
  static const notConfigured = 'NOT_CONFIGURED';
  static const notFound = 'NOT_FOUND';
  static const notPausable = 'NOT_PAUSABLE';
  static const notResumable = 'NOT_RESUMABLE';
  static const notCancellable = 'NOT_CANCELLABLE';
  static const backupBusy = 'BACKUP_BUSY';
  static const notOwner = 'NOT_OWNER';
  static const notRunning = 'NOT_RUNNING';

  static const vaultBadCredentials = 'vault_bad_credentials';
  static const vaultCorrupt = 'vault_corrupt';
  static const vaultUninitialized = 'vault_uninitialized';
  static const vaultConflict = 'vault_conflict';

  /// The call could not reach the native library.
  static const ffiError = 'FFI_ERROR';

  /// The native library answered with something that is not a JSON envelope.
  static const invalidResponse = 'INVALID_RESPONSE';

  /// The browser build has no native scheduler.
  static const unsupportedPlatform = 'UNSUPPORTED_PLATFORM';
}

/// A failed scheduler call. [message] never contains request input, so a vault
/// key passed to [SchedulerTransport.setVault] cannot leak through it.
class SchedulerException implements Exception {
  const SchedulerException(
    this.message, {
    required this.code,
    this.exitCode,
    this.owner,
    this.data,
  });

  final String message;
  final String code;
  final int? exitCode;
  final SchedulerSlotOwner? owner;
  final Map<String, dynamic>? data;

  bool get isBackupBusy => code == SchedulerErrorCodes.backupBusy;
  bool get isNotOwner => code == SchedulerErrorCodes.notOwner;

  @override
  String toString() => code.isEmpty ? message : '[$code] $message';
}

String _asString(Object? value) => value == null ? '' : value.toString();

int _asInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim()) ?? 0;
  return 0;
}

double _asDouble(Object? value) {
  if (value is double) return value;
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value.trim()) ?? 0;
  return 0;
}

bool _asBool(Object? value) => value == true;

Map<String, dynamic> _asMap(Object? value) {
  if (value is Map) return Map<String, dynamic>.from(value);
  return const {};
}

@immutable
class SchedulerConditionValues {
  const SchedulerConditionValues({
    required this.batteryPercent,
    required this.charging,
    required this.network,
    this.permissionBlocked = false,
  });

  final int batteryPercent;
  final bool charging;

  /// One of `wifi`, `cellular`, `ethernet`, `offline`.
  final String network;
  final bool permissionBlocked;

  Map<String, dynamic> toJson() => {
    'battery_percent': batteryPercent,
    'charging': charging,
    'network': network,
    'permission_blocked': permissionBlocked,
  };
}

@immutable
class SchedulerPaths {
  const SchedulerPaths({
    required this.dataDir,
    required this.databasePath,
    this.vaultPath = '',
    this.cacheDir = '',
    this.tempDir = '',
  });

  final String dataDir;
  final String databasePath;
  final String vaultPath;
  final String cacheDir;
  final String tempDir;

  Map<String, dynamic> toJson() => {
    'data_dir': dataDir,
    'database_path': databasePath,
    if (vaultPath.isNotEmpty) 'vault_path': vaultPath,
    if (cacheDir.isNotEmpty) 'cache_dir': cacheDir,
    if (tempDir.isNotEmpty) 'temp_dir': tempDir,
  };
}

@immutable
class SchedulerSlotOwner {
  const SchedulerSlotOwner({
    required this.kind,
    required this.jobId,
    required this.acquiredAt,
  });

  factory SchedulerSlotOwner.fromJson(Map<String, dynamic> json) =>
      SchedulerSlotOwner(
        kind: _asString(json['kind']),
        jobId: _asString(json['jobId']),
        acquiredAt: _asInt(json['acquiredAt']),
      );

  final String kind;
  final String jobId;
  final int acquiredAt;
}

@immutable
class SchedulerVaultState {
  const SchedulerVaultState({required this.unlocked, required this.reason});

  factory SchedulerVaultState.fromJson(Map<String, dynamic> json) =>
      SchedulerVaultState(
        unlocked: _asBool(json['unlocked']),
        reason: _asString(json['reason']),
      );

  static const notSet = SchedulerVaultState(unlocked: false, reason: 'not_set');

  final bool unlocked;

  /// Empty when unlocked, or `not_set`, `vault_locked`, `key_off_pending`.
  final String reason;

  bool get keyOffPending => reason == 'key_off_pending';
}

@immutable
class SchedulerActive {
  const SchedulerActive({
    required this.kind,
    required this.jobId,
    required this.pairId,
    required this.repositoryId,
    required this.title,
    required this.status,
    required this.progress,
    required this.filesDone,
    required this.filesTotal,
    required this.bytesDone,
    required this.bytesTotal,
    required this.paused,
  });

  factory SchedulerActive.fromJson(Map<String, dynamic> json) =>
      SchedulerActive(
        kind: _asString(json['kind']),
        jobId: _asString(json['jobId']),
        pairId: _asString(json['pairId']),
        repositoryId: _asString(json['repositoryId']),
        title: _asString(json['title']),
        status: _asString(json['status']),
        progress: _asDouble(json['progress']),
        filesDone: _asInt(json['filesDone']),
        filesTotal: _asInt(json['filesTotal']),
        bytesDone: _asInt(json['bytesDone']),
        bytesTotal: _asInt(json['bytesTotal']),
        paused: _asBool(json['paused']),
      );

  /// `backup`, `folderSync` or `maintenance`.
  final String kind;
  final String jobId;
  final String pairId;
  final String repositoryId;
  final String title;
  final String status;
  final double progress;
  final int filesDone;
  final int filesTotal;
  final int bytesDone;
  final int bytesTotal;
  final bool paused;

  bool get isBackup => kind == 'backup';
  bool get isFolderSync => kind == 'folderSync';
  bool get isMaintenance => kind == 'maintenance';
}

@immutable
class SchedulerJobSummary {
  const SchedulerJobSummary({
    required this.jobId,
    required this.repositoryId,
    required this.repositoryName,
    required this.triggerType,
    required this.status,
    required this.progress,
    required this.createdAt,
    required this.errorMessage,
  });

  factory SchedulerJobSummary.fromJson(Map<String, dynamic> json) =>
      SchedulerJobSummary(
        jobId: _asString(json['jobId']),
        repositoryId: _asString(json['repositoryId']),
        repositoryName: _asString(json['repositoryName']),
        triggerType: _asString(json['triggerType']),
        status: _asString(json['status']),
        progress: _asDouble(json['progress']),
        createdAt: _asInt(json['createdAt']),
        errorMessage: _asString(json['errorMessage']),
      );

  final String jobId;
  final String repositoryId;
  final String repositoryName;
  final String triggerType;
  final String status;
  final double progress;
  final int createdAt;
  final String errorMessage;
}

/// A due cleanup that waits behind a backup of its storage. Its
/// name is the backup's own name.
@immutable
class SchedulerWaitingCleanup {
  const SchedulerWaitingCleanup({
    required this.repositoryId,
    required this.name,
  });

  factory SchedulerWaitingCleanup.fromJson(Map<String, dynamic> json) =>
      SchedulerWaitingCleanup(
        repositoryId: _asString(json['repositoryId']),
        name: _asString(json['name']),
      );

  final String repositoryId;
  final String name;
}

@immutable
class SchedulerState {
  const SchedulerState({
    required this.running,
    required this.mode,
    required this.lease,
    required this.vault,
    required this.active,
    required this.queued,
    required this.paused,
    required this.permissionBlocked,
    required this.lastError,
    this.waitingCleanups = const [],
  });

  factory SchedulerState.fromJson(Map<String, dynamic> json) {
    final rawActive = json['active'];
    final rawQueued = json['queued'];
    final rawPaused = json['paused'];
    final rawVault = json['vault'];
    final rawWaiting = json['waitingCleanups'];
    return SchedulerState(
      running: _asBool(json['running']),
      mode: _asString(json['mode']),
      lease: _asString(json['lease']),
      vault: rawVault is Map
          ? SchedulerVaultState.fromJson(_asMap(rawVault))
          : SchedulerVaultState.notSet,
      active: rawActive is Map
          ? SchedulerActive.fromJson(_asMap(rawActive))
          : null,
      queued: rawQueued is List
          ? rawQueued
                .whereType<Map>()
                .map((entry) => SchedulerJobSummary.fromJson(_asMap(entry)))
                .toList(growable: false)
          : const [],
      paused: rawPaused is List
          ? rawPaused
                .whereType<Map>()
                .map((entry) => SchedulerJobSummary.fromJson(_asMap(entry)))
                .toList(growable: false)
          : const [],
      permissionBlocked: _asBool(json['permissionBlocked']),
      lastError: _asString(json['lastError']),
      waitingCleanups: rawWaiting is List
          ? rawWaiting
                .whereType<Map>()
                .map((entry) => SchedulerWaitingCleanup.fromJson(_asMap(entry)))
                .toList(growable: false)
          : const [],
    );
  }

  static const initial = SchedulerState(
    running: false,
    mode: '',
    lease: 'waiting',
    vault: SchedulerVaultState.notSet,
    active: null,
    queued: [],
    paused: [],
    permissionBlocked: false,
    lastError: '',
  );

  final bool running;
  final String mode;

  /// `held` or `waiting`.
  final String lease;
  final SchedulerVaultState vault;
  final SchedulerActive? active;
  final List<SchedulerJobSummary> queued;
  final List<SchedulerJobSummary> paused;
  final bool permissionBlocked;
  final String lastError;

  /// Cleanups waiting behind a backup of their storage. Desktop reads them
  /// here; phones read the Dart MaintenanceRunner instead.
  final List<SchedulerWaitingCleanup> waitingCleanups;

  bool get leaseHeld => lease == 'held';
  bool get hasActiveJob => active != null;
}

@immutable
class SchedulerStartResult {
  const SchedulerStartResult({required this.status, required this.lease});

  factory SchedulerStartResult.fromJson(Map<String, dynamic> json) =>
      SchedulerStartResult(
        status: _asString(json['status']),
        lease: _asString(json['lease']),
      );

  final String status;
  final String lease;
}

@immutable
class SchedulerStopResult {
  const SchedulerStopResult({required this.stopped, required this.reason});

  factory SchedulerStopResult.fromJson(Map<String, dynamic> json) =>
      SchedulerStopResult(
        stopped: _asBool(json['stopped']),
        reason: _asString(json['reason']),
      );

  final bool stopped;
  final String reason;
}

@immutable
class SchedulerWakeResult {
  const SchedulerWakeResult({required this.woken});

  factory SchedulerWakeResult.fromJson(Map<String, dynamic> json) =>
      SchedulerWakeResult(woken: _asBool(json['woken']));

  final bool woken;
}

@immutable
class SchedulerRunOnceResult {
  const SchedulerRunOnceResult({
    required this.status,
    required this.reason,
    required this.ran,
  });

  factory SchedulerRunOnceResult.fromJson(Map<String, dynamic> json) =>
      SchedulerRunOnceResult(
        status: _asString(json['status']),
        reason: _asString(json['reason']),
        ran: _asInt(json['ran']),
      );

  final String status;
  final String reason;
  final int ran;
}

@immutable
class SchedulerPauseResult {
  const SchedulerPauseResult({
    required this.paused,
    this.jobId = '',
    this.pausedCount,
  });

  factory SchedulerPauseResult.fromJson(Map<String, dynamic> json) {
    final rawPaused = json['paused'];
    if (rawPaused is num) {
      return SchedulerPauseResult(paused: true, pausedCount: rawPaused.toInt());
    }
    return SchedulerPauseResult(
      paused: rawPaused == true,
      jobId: _asString(json['jobId']),
    );
  }

  final bool paused;
  final String jobId;
  final int? pausedCount;
}

@immutable
class SchedulerResumeResult {
  const SchedulerResumeResult({required this.resumed, required this.jobId});

  factory SchedulerResumeResult.fromJson(Map<String, dynamic> json) =>
      SchedulerResumeResult(
        resumed: _asBool(json['resumed']),
        jobId: _asString(json['jobId']),
      );

  final bool resumed;
  final String jobId;
}

@immutable
class SchedulerCancelResult {
  const SchedulerCancelResult({
    required this.cancelled,
    required this.jobId,
    required this.kind,
  });

  factory SchedulerCancelResult.fromJson(Map<String, dynamic> json) =>
      SchedulerCancelResult(
        cancelled: _asBool(json['cancelled']),
        jobId: _asString(json['jobId']),
        kind: _asString(json['kind']),
      );

  final bool cancelled;
  final String jobId;
  final String kind;
}

@immutable
class SchedulerSetVaultResult {
  const SchedulerSetVaultResult({required this.vault, required this.vaultPath});

  factory SchedulerSetVaultResult.fromJson(Map<String, dynamic> json) =>
      SchedulerSetVaultResult(
        vault: SchedulerVaultState.fromJson(_asMap(json['vault'])),
        vaultPath: _asString(json['vaultPath']),
      );

  final SchedulerVaultState vault;
  final String vaultPath;
}

@immutable
class SchedulerClearVaultResult {
  const SchedulerClearVaultResult({
    required this.cleared,
    required this.pending,
  });

  factory SchedulerClearVaultResult.fromJson(Map<String, dynamic> json) =>
      SchedulerClearVaultResult(
        cleared: _asBool(json['cleared']),
        pending: _asBool(json['pending']),
      );

  final bool cleared;
  final bool pending;
}

@immutable
class SchedulerAcquireSlotResult {
  const SchedulerAcquireSlotResult({required this.acquired, this.owner});

  factory SchedulerAcquireSlotResult.fromJson(Map<String, dynamic> json) {
    final rawOwner = json['owner'];
    return SchedulerAcquireSlotResult(
      acquired: _asBool(json['acquired']),
      owner: rawOwner is Map
          ? SchedulerSlotOwner.fromJson(_asMap(rawOwner))
          : null,
    );
  }

  final bool acquired;
  final SchedulerSlotOwner? owner;
}

@immutable
class SchedulerReleaseSlotResult {
  const SchedulerReleaseSlotResult({
    required this.released,
    required this.jobId,
  });

  factory SchedulerReleaseSlotResult.fromJson(Map<String, dynamic> json) =>
      SchedulerReleaseSlotResult(
        released: _asBool(json['released']),
        jobId: _asString(json['jobId']),
      );

  final bool released;
  final String jobId;
}

@immutable
class SchedulerSetConditionsResult {
  const SchedulerSetConditionsResult({required this.updated});

  factory SchedulerSetConditionsResult.fromJson(Map<String, dynamic> json) =>
      SchedulerSetConditionsResult(updated: _asBool(json['updated']));

  final bool updated;
}

@immutable
class SchedulerCancelBackupJobResult {
  const SchedulerCancelBackupJobResult({required this.cancelled});

  factory SchedulerCancelBackupJobResult.fromJson(Map<String, dynamic> json) =>
      SchedulerCancelBackupJobResult(cancelled: _asBool(json['cancelled']));

  final bool cancelled;
}
