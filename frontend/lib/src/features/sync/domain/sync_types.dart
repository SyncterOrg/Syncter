import 'dart:convert';

import '../../../core/ffi/repository.dart';
import '../../../core/ignore/ignore_problem.dart';

/// What a job did: a backup, or a run of a folder sync pair.
enum SyncMode { backup, oneWay, twoWay }

/// What triggers a sync job.
enum SyncTrigger { manual, scheduled, onFileChange, onAppOpen }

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
      keepHourly: _readInt(json, 'hourly', 24),
      keepDaily: _readInt(json, 'daily', 7),
      keepWeekly: _readInt(json, 'weekly', 4),
      keepMonthly: _readInt(json, 'monthly', 6),
      keepYearly: _readInt(json, 'yearly', 2),
      autoCleanup: json['autoCleanup'] == true,
      autoCheck: json['autoCheck'] != false,
      checkIntervalHours: (json['checkIntervalHours'] as num?)?.toInt() ?? 168,
    );
  }

  /// What the automatic cleanup keeps, in short.
  String get cleanupLabel => autoCleanup
      ? 'Keep $keepDaily ${keepDaily == 1 ? 'day' : 'days'}'
      : 'Off';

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

  static int _readInt(Map<String, dynamic> json, String key, int fallback) {
    final value = json[key];
    return value is num ? value.toInt() : fallback;
  }

  static const defaults = RetentionPolicy();
}

/// When and how a backup location backs up on its own.
class SyncPolicy {
  final SyncTrigger trigger;
  final String? cronExpression;
  final int debounceSeconds;
  final List<String> syncSources;
  final RetentionPolicy retention;
  final NetworkConstraint network;
  final bool batteryAware;
  final bool chargingOnly;

  const SyncPolicy({
    this.trigger = SyncTrigger.manual,
    this.cronExpression,
    this.debounceSeconds = 60,
    this.syncSources = const [],
    this.retention = const RetentionPolicy(),
    this.network = NetworkConstraint.any,
    this.batteryAware = true,
    this.chargingOnly = false,
  });

  factory SyncPolicy.fromJson(Map<String, dynamic> json) {
    return SyncPolicy(
      trigger: _parseSyncTrigger(json['trigger'] as String?),
      cronExpression:
          (json['cronExpression'] as String?)?.trim().isNotEmpty == true
          ? json['cronExpression'] as String
          : null,
      debounceSeconds: (json['debounceSeconds'] as num?)?.toInt() ?? 60,
      syncSources: _parseStringList(json['syncSources']),
      retention: json['retention'] is Map
          ? RetentionPolicy.fromJson(
              Map<String, dynamic>.from(json['retention'] as Map),
            )
          : const RetentionPolicy(),
      network: _parseNetworkConstraint(json['network'] as String?),
      batteryAware: json['batteryAware'] != false,
      chargingOnly: json['chargingOnly'] == true,
    );
  }

  SyncPolicy copyWith({
    SyncTrigger? trigger,
    String? cronExpression,
    int? debounceSeconds,
    RetentionPolicy? retention,
    NetworkConstraint? network,
    bool? batteryAware,
    bool? chargingOnly,
  }) => SyncPolicy(
    trigger: trigger ?? this.trigger,
    cronExpression: cronExpression ?? this.cronExpression,
    debounceSeconds: debounceSeconds ?? this.debounceSeconds,
    syncSources: syncSources,
    retention: retention ?? this.retention,
    network: network ?? this.network,
    batteryAware: batteryAware ?? this.batteryAware,
    chargingOnly: chargingOnly ?? this.chargingOnly,
  );

  Map<String, dynamic> toJson() => {
    'trigger': trigger.name,
    if (cronExpression != null) 'cronExpression': cronExpression,
    'debounceSeconds': debounceSeconds,
    'syncSources': syncSources,
    'retention': retention.toJson(),
    'network': network.name,
    'batteryAware': batteryAware,
    'chargingOnly': chargingOnly,
  };

  static const defaults = SyncPolicy();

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

  /// The folder sync pair a run belongs to. Null for a backup.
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

  Duration? get duration {
    if (finishedAt == null) return null;
    final start = startedAt ?? createdAt;
    return finishedAt!.difference(start);
  }
}

/// Decodes the skipped-files JSON stored on a sync job row.
({
  int count,
  List<BackupPathIssue> skipped,
  List<String> emptySources,
  List<IgnoreProblem> ignoreProblems,
})
parseSyncJobSkippedJson(String? raw) {
  if (raw == null || raw.trim().isEmpty) {
    return (
      count: 0,
      skipped: const <BackupPathIssue>[],
      emptySources: const <String>[],
      ignoreProblems: const <IgnoreProblem>[],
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
    return (
      count: count,
      skipped: skipped,
      emptySources: emptySources,
      ignoreProblems: ignoreProblems,
    );
  } on Object {
    return (
      count: 0,
      skipped: const <BackupPathIssue>[],
      emptySources: const <String>[],
      ignoreProblems: const <IgnoreProblem>[],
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
}) => jsonEncode({
  'skipped_count': count,
  'skipped': skipped.map((entry) => entry.toJson()).toList(growable: false),
  'empty_sources': emptySources,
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
