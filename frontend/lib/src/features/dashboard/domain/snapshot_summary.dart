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
  }) = _SnapshotSummary;

  factory SnapshotSummary.fromJson(Map<String, dynamic> json) =>
      _$SnapshotSummaryFromJson(json);
}

@freezed
abstract class DashboardStats with _$DashboardStats {
  const factory DashboardStats({
    required int totalSnapshots,
    required double totalSizeGB,
    required int daysSinceLastBackup,
  }) = _DashboardStats;
}
