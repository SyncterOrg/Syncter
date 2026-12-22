import 'dart:convert';

import '../../../core/ffi/repository.dart';
import '../../../core/ignore/ignore_problem.dart';

/// Sync mode for a repository.
enum SyncMode { backup, oneWay, twoWay }

extension SyncModeX on SyncMode {
  bool get isBackup => this == SyncMode.backup;
  bool get isOneWay => this == SyncMode.oneWay;
  bool get isTwoWay => this == SyncMode.twoWay;
}

/// Direction of sync for oneWay mode.
enum SyncDirection { localToRemote, remoteToLocal, bidirectional }

extension SyncDirectionX on SyncDirection {
  bool get isLocalToRemote => this == SyncDirection.localToRemote;
  bool get isRemoteToLocal => this == SyncDirection.remoteToLocal;
  bool get isBidirectional => this == SyncDirection.bidirectional;
}

/// What triggers a sync job.
enum SyncTrigger { manual, scheduled, onFileChange, onAppOpen }

extension SyncTriggerX on SyncTrigger {
  bool get isManual => this == SyncTrigger.manual;
  bool get isScheduled => this == SyncTrigger.scheduled;
  bool get isOnFileChange => this == SyncTrigger.onFileChange;
  bool get isOnAppOpen => this == SyncTrigger.onAppOpen;
}

/// Conflict resolution strategy for two-way sync.
enum ConflictResolution { newer, local, remote, manual }

/// Status of a sync job.
enum SyncJobStatus {
  queued,
  active,
  done,
  failed,
  dead,
  paused,

  /// Stopped by the person.
  cancelled,

  /// Stopped by the device: the app was closed or the computer slept.
  interrupted,
}

extension SyncJobStatusX on SyncJobStatus {
  bool get isTerminal =>
      this == SyncJobStatus.done ||
      this == SyncJobStatus.failed ||
      this == SyncJobStatus.dead ||
      this == SyncJobStatus.cancelled ||
      this == SyncJobStatus.interrupted;

  bool get isRunning => this == SyncJobStatus.active;

  /// What "Back up now" tells the person once it is over.
  String get manualRunMessage => switch (this) {
    SyncJobStatus.active ||
    SyncJobStatus.queued => 'This backup is already running.',
    SyncJobStatus.paused => 'Backup paused.',
    SyncJobStatus.cancelled => 'Backup cancelled.',
    _ => 'Backup finished.',
  };
}

/// Network constraint for sync jobs.
enum NetworkConstraint { any, wifiOnly, unmeteredOnly }

/// Progress state for sync operations (rclone sync/copy/bisync).
class SyncProgress {
  final String messageType;
  final bool running;
  final String mode;
  final String phase;
  final int secondsElapsed;
  final int secondsRemaining;
  final double percentDone;
  final int totalFiles;
  final int filesDone;
  final int totalBytes;
  final int bytesDone;
  final int filesChecked;
  final int errorsCount;
  final int differences;

  const SyncProgress({
    this.messageType = 'status',
    this.running = false,
    this.mode = '',
    this.phase = '',
    this.secondsElapsed = 0,
    this.secondsRemaining = 0,
    this.percentDone = 0,
    this.totalFiles = 0,
    this.filesDone = 0,
    this.totalBytes = 0,
    this.bytesDone = 0,
    this.filesChecked = 0,
    this.errorsCount = 0,
    this.differences = 0,
  });

  factory SyncProgress.fromMap(Map<String, dynamic> map) {
    final percent = (_parseDouble(map['percent_done']))
        .clamp(0.0, 1.0)
        .toDouble();
    return SyncProgress(
      messageType: (map['message_type'] as String?) ?? 'status',
      running: map['running'] == true,
      mode: (map['mode'] as String?) ?? '',
      phase: (map['phase'] as String?) ?? '',
      secondsElapsed: _parseInt(map['seconds_elapsed']),
      secondsRemaining: _parseInt(map['seconds_remaining']),
      percentDone: percent,
      totalFiles: _parseInt(map['total_files']),
      filesDone: _parseInt(map['files_done']),
      totalBytes: _parseInt(map['total_bytes']),
      bytesDone: _parseInt(map['bytes_done']),
      filesChecked: _parseInt(map['files_checked']),
      errorsCount: _parseInt(map['errors_count']),
      differences: _parseInt(map['differences']),
    );
  }

  SyncProgress copyWith({
    bool? running,
    String? mode,
    String? phase,
    int? secondsElapsed,
    int? secondsRemaining,
    double? percentDone,
    int? totalFiles,
    int? filesDone,
    int? totalBytes,
    int? bytesDone,
    int? filesChecked,
    int? errorsCount,
    int? differences,
  }) {
    return SyncProgress(
      messageType: messageType,
      running: running ?? this.running,
      mode: mode ?? this.mode,
      phase: phase ?? this.phase,
      secondsElapsed: secondsElapsed ?? this.secondsElapsed,
      secondsRemaining: secondsRemaining ?? this.secondsRemaining,
      percentDone: percentDone ?? this.percentDone,
      totalFiles: totalFiles ?? this.totalFiles,
      filesDone: filesDone ?? this.filesDone,
      totalBytes: totalBytes ?? this.totalBytes,
      bytesDone: bytesDone ?? this.bytesDone,
      filesChecked: filesChecked ?? this.filesChecked,
      errorsCount: errorsCount ?? this.errorsCount,
      differences: differences ?? this.differences,
    );
  }

  static int _parseInt(dynamic raw) {
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    return 0;
  }

  static double _parseDouble(dynamic raw) {
    if (raw is double) return raw;
    if (raw is num) return raw.toDouble();
    return 0;
  }
}

/// Retention policy for backup snapshots.
class RetentionPolicy {
  final int keepHourly;
  final int keepDaily;
  final int keepWeekly;
  final int keepMonthly;
  final int keepYearly;
  final bool autoCleanup;
  final bool autoCheck;
  final int checkIntervalHours;

  const RetentionPolicy({
    this.keepHourly = 24,
    this.keepDaily = 7,
    this.keepWeekly = 4,
    this.keepMonthly = 6,
    this.keepYearly = 2,
    this.autoCleanup = false,
    this.autoCheck = true,
    this.checkIntervalHours = 168,
  });

  factory RetentionPolicy.fromJson(Map<String, dynamic> json) {
    return RetentionPolicy(
      keepHourly: _readInt(json, 'hourly', 'keepHourly', 24),
      keepDaily: _readInt(json, 'daily', 'keepDaily', 7),
      keepWeekly: _readInt(json, 'weekly', 'keepWeekly', 4),
      keepMonthly: _readInt(json, 'monthly', 'keepMonthly', 6),
      keepYearly: _readInt(json, 'yearly', 'keepYearly', 2),
      // The old autoPrune key never ran anything; users who set it must turn cleanup on again before versions are deleted.
      autoCleanup: json['autoCleanup'] == true,
      autoCheck: json['autoCheck'] != false,
      checkIntervalHours: (json['checkIntervalHours'] as num?)?.toInt() ?? 168,
    );
  }

  Map<String, dynamic> toJson() => {
    'hourly': keepHourly,
    'daily': keepDaily,
    'weekly': keepWeekly,
    'monthly': keepMonthly,
    'yearly': keepYearly,
    'autoCleanup': autoCleanup,
    'autoCheck': autoCheck,
    'checkIntervalHours': checkIntervalHours,
  };

  /// Reads a keep count, preferring the current lower-case key but falling
  /// back to the legacy camelCase key for policies persisted by older builds.
  static int _readInt(
    Map<String, dynamic> json,
    String key,
    String legacyKey,
    int fallback,
  ) {
    final value = json[key];
    if (value is num) return value.toInt();
    final legacyValue = json[legacyKey];
    if (legacyValue is num) return legacyValue.toInt();
    return fallback;
  }

  static const defaults = RetentionPolicy();
}

/// Sync policy configuration for a repository.
class SyncPolicy {
  final SyncMode mode;
  final SyncDirection direction;
  final SyncTrigger trigger;
  final String? cronExpression;
  final int debounceSeconds;
  final ConflictResolution conflictResolution;
  final List<String> syncSources;
  final RetentionPolicy retention;
  final NetworkConstraint network;
  final bool batteryAware;
  final bool chargingOnly;
  final bool deleteAtDest;

  const SyncPolicy({
    this.mode = SyncMode.backup,
    this.direction = SyncDirection.localToRemote,
    this.trigger = SyncTrigger.manual,
    this.cronExpression,
    this.debounceSeconds = 60,
    this.conflictResolution = ConflictResolution.newer,
    this.syncSources = const [],
    this.retention = const RetentionPolicy(),
    this.network = NetworkConstraint.any,
    this.batteryAware = true,
    this.chargingOnly = false,
    this.deleteAtDest = false,
  });

  factory SyncPolicy.fromJson(Map<String, dynamic> json) {
    return SyncPolicy(
      mode: _parseSyncMode(json['mode'] as String?),
      direction: _parseSyncDirection(json['direction'] as String?),
      trigger: _parseSyncTrigger(json['trigger'] as String?),
      cronExpression:
          (json['cronExpression'] as String?)?.trim().isNotEmpty == true
          ? json['cronExpression'] as String
          : null,
      debounceSeconds: (json['debounceSeconds'] as num?)?.toInt() ?? 60,
      conflictResolution: _parseConflictResolution(
        json['conflictResolution'] as String?,
      ),
      syncSources: _parseStringList(json['syncSources']),
      retention: json['retention'] is Map
          ? RetentionPolicy.fromJson(
              Map<String, dynamic>.from(json['retention'] as Map),
            )
          : const RetentionPolicy(),
      network: _parseNetworkConstraint(json['network'] as String?),
      batteryAware: json['batteryAware'] != false,
      chargingOnly: json['chargingOnly'] == true,
      deleteAtDest: json['deleteAtDest'] == true,
    );
  }

  SyncPolicy copyWith({
    SyncMode? mode,
    SyncTrigger? trigger,
    String? cronExpression,
    int? debounceSeconds,
    RetentionPolicy? retention,
    NetworkConstraint? network,
    bool? batteryAware,
    bool? chargingOnly,
  }) => SyncPolicy(
    mode: mode ?? this.mode,
    direction: direction,
    trigger: trigger ?? this.trigger,
    cronExpression: cronExpression ?? this.cronExpression,
    debounceSeconds: debounceSeconds ?? this.debounceSeconds,
    conflictResolution: conflictResolution,
    syncSources: syncSources,
    retention: retention ?? this.retention,
    network: network ?? this.network,
    batteryAware: batteryAware ?? this.batteryAware,
    chargingOnly: chargingOnly ?? this.chargingOnly,
    deleteAtDest: deleteAtDest,
  );

  Map<String, dynamic> toJson() => {
    'mode': mode.name,
    'direction': direction.name,
    'trigger': trigger.name,
    if (cronExpression != null) 'cronExpression': cronExpression,
    'debounceSeconds': debounceSeconds,
    'conflictResolution': conflictResolution.name,
    'syncSources': syncSources,
    'retention': retention.toJson(),
    'network': network.name,
    'batteryAware': batteryAware,
    'chargingOnly': chargingOnly,
    'deleteAtDest': deleteAtDest,
  };

  static const defaults = SyncPolicy();

  static SyncMode _parseSyncMode(String? value) {
    switch (value) {
      case 'oneWay':
        return SyncMode.oneWay;
      case 'twoWay':
        return SyncMode.twoWay;
      default:
        return SyncMode.backup;
    }
  }

  static SyncDirection _parseSyncDirection(String? value) {
    switch (value) {
      case 'remoteToLocal':
        return SyncDirection.remoteToLocal;
      case 'bidirectional':
        return SyncDirection.bidirectional;
      default:
        return SyncDirection.localToRemote;
    }
  }

  static SyncTrigger _parseSyncTrigger(String? value) {
    switch (value) {
      case 'scheduled':
        return SyncTrigger.scheduled;
      case 'onFileChange':
        return SyncTrigger.onFileChange;
      case 'onAppOpen':
        return SyncTrigger.onAppOpen;
      default:
        return SyncTrigger.manual;
    }
  }

  static ConflictResolution _parseConflictResolution(String? value) {
    switch (value) {
      case 'local':
        return ConflictResolution.local;
      case 'remote':
        return ConflictResolution.remote;
      case 'manual':
        return ConflictResolution.manual;
      default:
        return ConflictResolution.newer;
    }
  }

  static NetworkConstraint _parseNetworkConstraint(String? value) {
    switch (value) {
      case 'wifiOnly':
        return NetworkConstraint.wifiOnly;
      case 'unmeteredOnly':
        return NetworkConstraint.unmeteredOnly;
      default:
        return NetworkConstraint.any;
    }
  }

  static List<String> _parseStringList(dynamic value) {
    if (value is List) return value.map((e) => e.toString()).toList();
    return [];
  }
}

/// A sync job record representing a single sync/backup operation.
class SyncJob {
  final String id;
  final String repositoryId;

  /// The folder-sync pair a non-backup job belongs to, when known. Stored in
  /// the existing `skipped_json` column so it survives an app restart without
  /// a schema change.
  final String? pairId;
  final SyncMode syncMode;
  final String triggerType;
  final SyncJobStatus status;
  final double progress;
  final int filesChecked;
  final int filesChanged;
  final int bytesTransferred;
  final String? snapshotId;
  final String? errorMessage;
  final int retryCount;
  final DateTime? startedAt;
  final DateTime? finishedAt;
  final DateTime createdAt;
  final int skippedCount;
  final List<BackupPathIssue> skipped;
  final List<String> emptySources;
  final List<IgnoreProblem> ignoreProblems;

  /// Display label for the pair's own mode ("Copy", "Two-way"), set when a
  /// row is built from a `sync_runs` row instead of `sync_jobs`.
  /// Not persisted: `sync_jobs` keeps its own mode column.
  final String? modeLabel;

  /// Pair name of a folder-sync row, for the skipped-files sheet subtitle.
  final String? pairName;

  /// The rose status line of a run stopped by folder access,
  /// e.g. "Sync stopped · Can't read Documents". Null for every other row.
  final String? stopDetail;

  /// The amber status line of a run that stopped
  /// because one side became empty, e.g. "Sync stopped · “Edits” is empty".
  final String? emptySideDetail;

  /// The amber status line of a run waiting through its three
  /// empty-side tries, e.g. "Waiting for “Backup” · try 2 of 3".
  final String? waitingDetail;

  bool get hasSkippedFiles => skippedCount > 0;

  SyncJob({
    required this.id,
    required this.repositoryId,
    this.pairId,
    required this.syncMode,
    required this.triggerType,
    required this.status,
    this.progress = 0,
    this.filesChecked = 0,
    this.filesChanged = 0,
    this.bytesTransferred = 0,
    this.snapshotId,
    this.errorMessage,
    this.retryCount = 0,
    this.startedAt,
    this.finishedAt,
    DateTime? createdAt,
    this.skippedCount = 0,
    this.skipped = const [],
    this.emptySources = const [],
    this.ignoreProblems = const [],
    this.modeLabel,
    this.pairName,
    this.stopDetail,
    this.emptySideDetail,
    this.waitingDetail,
  }) : createdAt = createdAt ?? DateTime.now();

  SyncJob copyWith({
    String? id,
    String? repositoryId,
    String? pairId,
    SyncMode? syncMode,
    String? triggerType,
    SyncJobStatus? status,
    double? progress,
    int? filesChecked,
    int? filesChanged,
    int? bytesTransferred,
    String? snapshotId,
    String? errorMessage,
    int? retryCount,
    DateTime? startedAt,
    DateTime? finishedAt,
    DateTime? createdAt,
    int? skippedCount,
    List<BackupPathIssue>? skipped,
    List<String>? emptySources,
    List<IgnoreProblem>? ignoreProblems,
  }) {
    return SyncJob(
      id: id ?? this.id,
      repositoryId: repositoryId ?? this.repositoryId,
      pairId: pairId ?? this.pairId,
      syncMode: syncMode ?? this.syncMode,
      triggerType: triggerType ?? this.triggerType,
      status: status ?? this.status,
      progress: progress ?? this.progress,
      filesChecked: filesChecked ?? this.filesChecked,
      filesChanged: filesChanged ?? this.filesChanged,
      bytesTransferred: bytesTransferred ?? this.bytesTransferred,
      snapshotId: snapshotId ?? this.snapshotId,
      errorMessage: errorMessage ?? this.errorMessage,
      retryCount: retryCount ?? this.retryCount,
      startedAt: startedAt ?? this.startedAt,
      finishedAt: finishedAt ?? this.finishedAt,
      createdAt: createdAt ?? this.createdAt,
      skippedCount: skippedCount ?? this.skippedCount,
      skipped: skipped ?? this.skipped,
      emptySources: emptySources ?? this.emptySources,
      ignoreProblems: ignoreProblems ?? this.ignoreProblems,
    );
  }

  factory SyncJob.fromMap(Map<String, dynamic> map) {
    final report = parseSyncJobSkippedJson(map['skipped_json'] as String?);
    final rawSkipped = map['skipped'];
    final skipped = rawSkipped is List
        ? rawSkipped.map(BackupPathIssue.fromMap).toList(growable: false)
        : report.skipped;
    final rawEmpty = map['empty_sources'];
    final emptySources = rawEmpty is List
        ? rawEmpty.map((e) => e.toString()).toList(growable: false)
        : report.emptySources;
    final rawCount = map['skipped_count'];
    final skippedCount = rawCount is num
        ? rawCount.toInt()
        : report.count > 0
        ? report.count
        : skipped.length;
    return SyncJob(
      id: map['id'] as String,
      repositoryId: map['repository_id'] as String,
      pairId: (map['pair_id'] as String?) ?? report.pairId,
      syncMode: SyncPolicy._parseSyncMode(map['sync_mode'] as String?),
      triggerType: (map['trigger_type'] as String?) ?? 'manual',
      status: _parseJobStatusStatic(map['status'] as String?),
      progress: (map['progress'] as num?)?.toDouble() ?? 0,
      filesChecked: (map['files_checked'] as num?)?.toInt() ?? 0,
      filesChanged: (map['files_changed'] as num?)?.toInt() ?? 0,
      bytesTransferred: (map['bytes_transferred'] as num?)?.toInt() ?? 0,
      snapshotId: map['snapshot_id'] as String?,
      errorMessage: map['error_message'] as String?,
      retryCount: (map['retry_count'] as num?)?.toInt() ?? 0,
      startedAt: map['started_at'] is int
          ? DateTime.fromMillisecondsSinceEpoch(map['started_at'] as int)
          : null,
      finishedAt: map['finished_at'] is int
          ? DateTime.fromMillisecondsSinceEpoch(map['finished_at'] as int)
          : null,
      createdAt: map['created_at'] is int
          ? DateTime.fromMillisecondsSinceEpoch(map['created_at'] as int)
          : DateTime.now(),
      skippedCount: skippedCount,
      skipped: skipped,
      emptySources: emptySources,
      ignoreProblems: report.ignoreProblems,
    );
  }

  Map<String, dynamic> toMap() => {
    'id': id,
    'repository_id': repositoryId,
    if (pairId != null) 'pair_id': pairId,
    'sync_mode': syncMode.name,
    'trigger_type': triggerType,
    'status': status.name,
    'progress': progress,
    'files_checked': filesChecked,
    'files_changed': filesChanged,
    'bytes_transferred': bytesTransferred,
    if (snapshotId != null) 'snapshot_id': snapshotId,
    if (errorMessage != null) 'error_message': errorMessage,
    'retry_count': retryCount,
    if (startedAt != null) 'started_at': startedAt!.millisecondsSinceEpoch,
    if (finishedAt != null) 'finished_at': finishedAt!.millisecondsSinceEpoch,
    'created_at': createdAt.millisecondsSinceEpoch,
    if (pairId != null ||
        skippedCount > 0 ||
        skipped.isNotEmpty ||
        emptySources.isNotEmpty)
      'skipped_json': encodeSyncJobSkippedJson(
        count: skippedCount,
        skipped: skipped,
        emptySources: emptySources,
        ignoreProblems: ignoreProblems,
        pairId: pairId,
      ),
  };

  static SyncJobStatus _parseJobStatusStatic(String? value) {
    switch (value) {
      case 'active':
        return SyncJobStatus.active;
      case 'done':
        return SyncJobStatus.done;
      case 'failed':
        return SyncJobStatus.failed;
      case 'dead':
        return SyncJobStatus.dead;
      case 'cancelled':
        return SyncJobStatus.cancelled;
      case 'interrupted':
        return SyncJobStatus.interrupted;
      case 'paused':
        return SyncJobStatus.paused;
      default:
        return SyncJobStatus.queued;
    }
  }

  Duration? get duration {
    if (finishedAt == null) return null;
    final start = startedAt ?? createdAt;
    return finishedAt!.difference(start);
  }
}

/// Result from a sync operation.
class SyncResult {
  final SyncMode mode;
  final bool success;
  final String? error;
  final String? errorCode;
  final int filesChecked;
  final int filesSynced;
  final int differences;
  final List<String> conflicts;
  final String? snapshotId;
  final int totalFiles;
  final int totalBytes;

  const SyncResult({
    required this.mode,
    required this.success,
    this.error,
    this.errorCode,
    this.filesChecked = 0,
    this.filesSynced = 0,
    this.differences = 0,
    this.conflicts = const [],
    this.snapshotId,
    this.totalFiles = 0,
    this.totalBytes = 0,
  });

  factory SyncResult.fromMap(Map<String, dynamic> map, SyncMode mode) {
    final data = map['data'] as Map<String, dynamic>?;
    return SyncResult(
      mode: mode,
      success: map['success'] == true,
      error: map['error'] as String?,
      errorCode: map['code'] as String?,
      filesChecked: (data?['files_checked'] as num?)?.toInt() ?? 0,
      filesSynced: (data?['files_synced'] as num?)?.toInt() ?? 0,
      differences: (data?['differences'] as num?)?.toInt() ?? 0,
      conflicts:
          (data?['conflicts'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      snapshotId: data?['snapshot_id'] as String?,
      totalFiles: (data?['total_files'] as num?)?.toInt() ?? 0,
      totalBytes: (data?['total_bytes'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Decodes the skipped-files JSON stored on a sync job row.
({
  int count,
  List<BackupPathIssue> skipped,
  List<String> emptySources,
  List<IgnoreProblem> ignoreProblems,
  String? pairId,
})
parseSyncJobSkippedJson(String? raw) {
  if (raw == null || raw.trim().isEmpty) {
    return (
      count: 0,
      skipped: const <BackupPathIssue>[],
      emptySources: const <String>[],
      ignoreProblems: const <IgnoreProblem>[],
      pairId: null,
    );
  }
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      return (
        count: 0,
        skipped: const <BackupPathIssue>[],
        emptySources: const <String>[],
        ignoreProblems: const <IgnoreProblem>[],
        pairId: null,
      );
    }
    final rawSkipped = decoded['skipped'];
    final skipped = rawSkipped is List
        ? rawSkipped.map(BackupPathIssue.fromMap).toList(growable: false)
        : const <BackupPathIssue>[];
    final rawEmpty = decoded['empty_sources'];
    final emptySources = rawEmpty is List
        ? rawEmpty.map((e) => e.toString()).toList(growable: false)
        : const <String>[];
    final rawCount = decoded['skipped_count'];
    final count = rawCount is num
        ? rawCount.toInt()
        : int.tryParse('${rawCount ?? ''}') ?? skipped.length;
    final ignoreProblems = IgnoreProblem.listFromJson(
      decoded['ignore_problems'],
    );
    final rawPairId = decoded['pair_id'];
    final pairId = rawPairId is String && rawPairId.trim().isNotEmpty
        ? rawPairId
        : null;
    return (
      count: count,
      skipped: skipped,
      emptySources: emptySources,
      ignoreProblems: ignoreProblems,
      pairId: pairId,
    );
  } on Object {
    return (
      count: 0,
      skipped: const <BackupPathIssue>[],
      emptySources: const <String>[],
      ignoreProblems: const <IgnoreProblem>[],
      pairId: null,
    );
  }
}

/// Encodes the skipped-files report saved with a sync job.
String encodeSyncJobSkippedJson({
  required int count,
  required List<BackupPathIssue> skipped,
  required List<String> emptySources,
  List<IgnoreProblem> ignoreProblems = const [],
  int? ignoreProblemsCount,
  String? pairId,
}) => jsonEncode({
  'skipped_count': count,
  'skipped': skipped.map((entry) => entry.toJson()).toList(growable: false),
  'empty_sources': emptySources,
  if (pairId != null && pairId.isNotEmpty) 'pair_id': pairId,
  if (ignoreProblems.isNotEmpty)
    'ignore_problems': ignoreProblems
        .map(
          (problem) => {
            'file': problem.file,
            'kind': problem.kind.wireValue,
            if (problem.line > 0) 'line': problem.line,
            if (problem.include.isNotEmpty) 'include': problem.include,
          },
        )
        .toList(growable: false),
  // The list is capped; the exact total goes with it.
  if (ignoreProblemsCount != null && ignoreProblemsCount > 0)
    'ignore_problems_count': ignoreProblemsCount,
});
