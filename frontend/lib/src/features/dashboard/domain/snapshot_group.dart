import 'package:freezed_annotation/freezed_annotation.dart';

import 'snapshot_summary.dart';

part 'snapshot_group.freezed.dart';
part 'snapshot_group.g.dart';

/// How to group snapshot versions in the version list.
enum SnapshotGroupBy { hostPath, host, tag, none }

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

  /// Display label: tag/host groups use their key, otherwise paths.
  String get displayLabel {
    if (groupKey.startsWith('tag:')) return groupKey.substring(4);
    if (groupKey.startsWith('host:')) {
      final host = groupKey.substring(5);
      return host.isEmpty ? 'Unknown host' : host;
    }
    if (paths.isNotEmpty) return paths.join(', ');
    return hostname.isEmpty ? 'Unknown' : hostname;
  }

  /// Filters snapshots by free text, host and tag. Empty filters are ignored.
  static List<SnapshotSummary> filterSnapshots(
    List<SnapshotSummary> snapshots, {
    String query = '',
    String? host,
    String? tag,
  }) {
    final needle = query.trim().toLowerCase();
    return snapshots
        .where((snapshot) {
          if (host != null && host.isNotEmpty && snapshot.hostname != host) {
            return false;
          }
          if (tag != null && tag.isNotEmpty && !snapshot.tags.contains(tag)) {
            return false;
          }
          if (needle.isEmpty) return true;
          final haystack = [
            snapshot.id,
            snapshot.hostname,
            ...snapshot.paths,
            ...snapshot.tags,
          ].join(' ').toLowerCase();
          return haystack.contains(needle);
        })
        .toList(growable: false);
  }

  /// Groups a flat list of snapshots. Defaults to host + paths for backward
  /// compatibility; tag grouping uses the first tag per snapshot.
  static List<SnapshotGroup> groupSnapshots(
    List<SnapshotSummary> snapshots, {
    SnapshotGroupBy groupBy = SnapshotGroupBy.hostPath,
  }) {
    final groups = <String, List<SnapshotSummary>>{};

    for (final sn in snapshots) {
      final sortedPaths = List<String>.from(sn.paths)..sort();
      final String key;
      switch (groupBy) {
        case SnapshotGroupBy.hostPath:
          key = '${sn.hostname}:${sortedPaths.join(',')}';
          break;
        case SnapshotGroupBy.host:
          key = 'host:${sn.hostname}';
          break;
        case SnapshotGroupBy.tag:
          key = 'tag:${sn.tags.isEmpty ? 'untagged' : sn.tags.first}';
          break;
        case SnapshotGroupBy.none:
          key = 'snapshot:${sn.id}';
          break;
      }
      (groups[key] ??= []).add(sn);
    }

    return groups.entries.map((e) {
      final sorted = List<SnapshotSummary>.from(e.value)
        ..sort((a, b) => b.time.compareTo(a.time));
      final latest = sorted.first;
      return SnapshotGroup(
        groupKey: e.key,
        hostname: latest.hostname,
        paths:
            groupBy == SnapshotGroupBy.hostPath ||
                groupBy == SnapshotGroupBy.none
            ? latest.paths
            : const [],
        versions: sorted,
      );
    }).toList()..sort((a, b) => b.latest.time.compareTo(a.latest.time));
  }
}
