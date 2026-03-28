import 'package:freezed_annotation/freezed_annotation.dart';
import 'snapshot_summary.dart';

part 'snapshot_group.freezed.dart';
part 'snapshot_group.g.dart';

/// A logical group of snapshots that share the same host + paths.
/// Each group represents one "backup target" with multiple versions.
@freezed
abstract class SnapshotGroup with _$SnapshotGroup {
  const factory SnapshotGroup({
    /// Composite key: "host:path1,path2,..."
    required String groupKey,
    required String hostname,
    @Default([]) List<String> paths,

    /// Snapshots sorted newest-first.
    @Default([]) List<SnapshotSummary> versions,
  }) = _SnapshotGroup;

  const SnapshotGroup._();

  factory SnapshotGroup.fromJson(Map<String, dynamic> json) =>
      _$SnapshotGroupFromJson(json);

  /// The most recent snapshot in this group.
  SnapshotSummary get latest => versions.first;

  /// How many versions (snapshots) are in this group.
  int get versionCount => versions.length;

  /// Display label: uses paths if available, otherwise hostname.
  String get displayLabel {
    if (paths.isNotEmpty) return paths.join(', ');
    return hostname.isEmpty ? 'Unknown' : hostname;
  }

  /// Groups a flat list of snapshots into [SnapshotGroup]s by host + paths.
  static List<SnapshotGroup> groupSnapshots(List<SnapshotSummary> snapshots) {
    final groups = <String, List<SnapshotSummary>>{};

    for (final sn in snapshots) {
      final sortedPaths = List<String>.from(sn.paths)..sort();
      final key = '${sn.hostname}:${sortedPaths.join(',')}';
      (groups[key] ??= []).add(sn);
    }

    return groups.entries.map((e) {
      final sorted = List<SnapshotSummary>.from(e.value)
        ..sort((a, b) => b.time.compareTo(a.time));
      final latest = sorted.first;
      return SnapshotGroup(
        groupKey: e.key,
        hostname: latest.hostname,
        paths: latest.paths,
        versions: sorted,
      );
    }).toList()
      ..sort((a, b) => b.latest.time.compareTo(a.latest.time));
  }
}
