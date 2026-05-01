import 'package:freezed_annotation/freezed_annotation.dart';

part 'diff_result.freezed.dart';
part 'diff_result.g.dart';

/// A single change between two snapshots.
@freezed
abstract class DiffChange with _$DiffChange {
  const factory DiffChange({
    required String path,

    /// One of: "+", "-", "U", "T" (added, removed, updated content, type changed).
    required String modifier,
  }) = _DiffChange;

  factory DiffChange.fromJson(Map<String, dynamic> json) =>
      _$DiffChangeFromJson(json);
}

/// Byte-level stats for diff additions/removals.
@freezed
abstract class DiffStat with _$DiffStat {
  const factory DiffStat({
    @Default(0) int files,
    @Default(0) int dirs,
    @Default(0) int others,
    @Default(0) int dataBlobs,
    @Default(0) int treeBlobs,
    @Default(0) int bytes,
  }) = _DiffStat;

  factory DiffStat.fromJson(Map<String, dynamic> json) =>
      _$DiffStatFromJson(json);
}

/// Aggregate stats for a snapshot diff.
@freezed
abstract class DiffStats with _$DiffStats {
  const factory DiffStats({
    @Default(0) int changedFiles,
    required DiffStat added,
    required DiffStat removed,
  }) = _DiffStats;

  factory DiffStats.fromJson(Map<String, dynamic> json) =>
      _$DiffStatsFromJson(json);
}

/// Complete result of diffing two snapshots.
@freezed
abstract class DiffResult with _$DiffResult {
  const factory DiffResult({
    @Default([]) List<DiffChange> changes,
    required DiffStats stats,
  }) = _DiffResult;

  const DiffResult._();

  factory DiffResult.fromJson(Map<String, dynamic> json) =>
      _$DiffResultFromJson(json);

  factory DiffResult.fromFfiData(Map<String, dynamic> data) {
    final changesList =
        (data['changes'] as List?)
            ?.map((c) => DiffChange.fromJson(c as Map<String, dynamic>))
            .toList() ??
        [];
    final statsMap = data['stats'] as Map<String, dynamic>? ?? {};
    return DiffResult(
      changes: changesList,
      stats: DiffStats(
        changedFiles: (statsMap['changed_files'] as num?)?.toInt() ?? 0,
        added: DiffStat.fromJson(
          statsMap['added'] as Map<String, dynamic>? ?? {},
        ),
        removed: DiffStat.fromJson(
          statsMap['removed'] as Map<String, dynamic>? ?? {},
        ),
      ),
    );
  }
}
