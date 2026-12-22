import 'package:freezed_annotation/freezed_annotation.dart';

part 'snapshot_summary.freezed.dart';
part 'snapshot_summary.g.dart';

@freezed
abstract class SnapshotSummary with _$SnapshotSummary {
  const factory SnapshotSummary({
    required String id,
    required DateTime time,
    @Default([]) List<String> paths,
    @Default('') String hostname,
    @Default('') String username,
    @Default([]) List<String> tags,

    /// Files processed by the backup that created this version, from the
    /// restic snapshot summary. Null for older snapshots without a summary.
    @JsonKey(name: 'files') int? fileCount,

    /// Bytes processed by the backup that created this version. Null for
    /// older snapshots without a summary.
    @JsonKey(name: 'size') int? totalBytes,
  }) = _SnapshotSummary;

  factory SnapshotSummary.fromJson(Map<String, dynamic> json) =>
      _$SnapshotSummaryFromJson(json);
}

@freezed
abstract class DashboardStats with _$DashboardStats {
  const factory DashboardStats({
    required int totalSnapshots,

    /// Packed (deduplicated) storage size in bytes. 0 if not yet fetched.
    @Default(0) int totalSizeBytes,
    required int daysSinceLastBackup,

    /// Number of files in the latest snapshot. 0 if not yet fetched.
    @Default(0) int totalFileCount,

    /// Compression space saving percentage. 0 if not applicable.
    @Default(0.0) double compressionSpaceSaving,

    /// Compression ratio. 0 if not applicable.
    @Default(0.0) double compressionRatio,

    /// Time of the newest snapshot, when one exists.
    DateTime? lastBackupTime,

    /// Whether real stats have been loaded from the repository.
    @Default(false) bool statsLoaded,
  }) = _DashboardStats;

  // Legacy helper: GB value derived from totalSizeBytes.
  // ignore: unused_element
  const DashboardStats._();
  double get totalSizeGB => totalSizeBytes / (1024 * 1024 * 1024);
}
