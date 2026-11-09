import 'package:test/test.dart';
import 'package:syncter/src/features/dashboard/domain/snapshot_group.dart';
import 'package:syncter/src/features/dashboard/domain/snapshot_summary.dart';

void main() {
  final base = DateTime.utc(2026, 1, 1);
  final snapshots = [
    SnapshotSummary(
      id: 'a1',
      time: base,
      paths: const ['/Users/me/Documents'],
      hostname: 'laptop',
      tags: const ['work'],
    ),
    SnapshotSummary(
      id: 'a2',
      time: base.add(const Duration(days: 1)),
      paths: const ['/Users/me/Documents'],
      hostname: 'laptop',
      tags: const ['work'],
    ),
    SnapshotSummary(
      id: 'b1',
      time: base.add(const Duration(days: 2)),
      paths: const ['/Users/me/Photos'],
      hostname: 'desktop',
      tags: const ['photos'],
    ),
  ];

  group('filterSnapshots', () {
    test('filters by path text, host and tag', () {
      expect(
        SnapshotGroup.filterSnapshots(snapshots, query: 'photos'),
        [snapshots[2]],
      );
      expect(
        SnapshotGroup.filterSnapshots(snapshots, host: 'laptop'),
        [snapshots[0], snapshots[1]],
      );
      expect(
        SnapshotGroup.filterSnapshots(snapshots, tag: 'work'),
        [snapshots[0], snapshots[1]],
      );
      expect(
        SnapshotGroup.filterSnapshots(
          snapshots,
          query: 'documents',
          host: 'desktop',
        ),
        isEmpty,
      );
    });
  });

  group('groupSnapshots', () {
    test('defaults to host + path', () {
      final groups = SnapshotGroup.groupSnapshots(snapshots);
      expect(groups, hasLength(2));
      expect(groups.first.versionCount, 1);
      expect(groups.last.versionCount, 2);
    });

    test('groups by host, tag and individual snapshot', () {
      final byHost = SnapshotGroup.groupSnapshots(
        snapshots,
        groupBy: SnapshotGroupBy.host,
      );
      expect(byHost.map((group) => group.displayLabel), [
        'desktop',
        'laptop',
      ]);

      final byTag = SnapshotGroup.groupSnapshots(
        snapshots,
        groupBy: SnapshotGroupBy.tag,
      );
      expect(byTag.map((group) => group.displayLabel).toSet(), {
        'photos',
        'work',
      });

      final individual = SnapshotGroup.groupSnapshots(
        snapshots,
        groupBy: SnapshotGroupBy.none,
      );
      expect(individual, hasLength(3));
      expect(individual.every((group) => group.versionCount == 1), isTrue);
    });
  });
}
