import 'dart:convert';

import 'package:drift/drift.dart' as drift;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../domain/snapshot_summary.dart';

final repositoryMetadataStoreProvider = Provider<RepositoryMetadataStore>((ref) {
  return RepositoryMetadataStore(ref.watch(appDatabaseProvider));
});

@Deprecated('Use repositoryMetadataStoreProvider instead.')
final repositoryMetadataCacheServiceProvider =
    Provider<RepositoryMetadataStore>((ref) {
      return ref.watch(repositoryMetadataStoreProvider);
    });

class StoredRepositorySnapshotData {
  final String repositoryId;
  final String snapshotIdsFingerprint;
  final List<SnapshotSummary> summaries;
  final DashboardStats stats;
  final DateTime lastFetchedAt;
  final DateTime lastValidatedAt;

  const StoredRepositorySnapshotData({
    required this.repositoryId,
    required this.snapshotIdsFingerprint,
    required this.summaries,
    required this.stats,
    required this.lastFetchedAt,
    required this.lastValidatedAt,
  });

  bool isFresh(Duration maxAge, {DateTime? now}) {
    final currentTime = now ?? DateTime.now();
    return currentTime.difference(lastValidatedAt) <= maxAge;
  }
}

@Deprecated('Use StoredRepositorySnapshotData instead.')
typedef CachedRepositorySnapshotBundle = StoredRepositorySnapshotData;

class RepositoryMetadataStore {
  final AppDatabase _database;

  RepositoryMetadataStore(this._database);

  String snapshotIdsFingerprint(Iterable<String> snapshotIds) {
    final normalized =
        snapshotIds.map((id) => id.trim()).where((id) => id.isNotEmpty).toList()
          ..sort();
    return jsonEncode(normalized);
  }

  DashboardStats buildStats(List<SnapshotSummary> summaries) {
    var daysSinceLastBackup = -1;
    if (summaries.isNotEmpty) {
      daysSinceLastBackup = DateTime.now()
          .difference(summaries.first.time)
          .inDays;
    }

    return DashboardStats(
      totalSnapshots: summaries.length,
      totalSizeGB: 0,
      daysSinceLastBackup: daysSinceLastBackup,
    );
  }

  Future<StoredRepositorySnapshotData?> getRepositorySnapshotData(
    String repositoryId,
  ) async {
    final row =
        await (_database.select(_database.repositorySnapshotRecords)
              ..where((table) => table.repositoryId.equals(repositoryId)))
            .getSingleOrNull();
    if (row == null) {
      return null;
    }

    try {
      final rawSummaries = jsonDecode(row.summariesJson) as List<dynamic>;
      final summaries =
          rawSummaries
              .map(
                (entry) => SnapshotSummary.fromJson(
                  Map<String, dynamic>.from(entry as Map),
                ),
              )
              .toList()
            ..sort((a, b) => b.time.compareTo(a.time));

      final rawStats = Map<String, dynamic>.from(
        jsonDecode(row.statsJson) as Map,
      );
      return StoredRepositorySnapshotData(
        repositoryId: row.repositoryId,
        snapshotIdsFingerprint: row.snapshotIdsFingerprint,
        summaries: summaries,
        stats: DashboardStats(
          totalSnapshots:
              (rawStats['totalSnapshots'] as num?)?.toInt() ?? summaries.length,
          totalSizeGB: (rawStats['totalSizeGB'] as num?)?.toDouble() ?? 0,
          daysSinceLastBackup:
              (rawStats['daysSinceLastBackup'] as num?)?.toInt() ??
              buildStats(summaries).daysSinceLastBackup,
        ),
        lastFetchedAt: DateTime.fromMillisecondsSinceEpoch(row.lastFetchedAt),
        lastValidatedAt: DateTime.fromMillisecondsSinceEpoch(
          row.lastValidatedAt,
        ),
      );
    } catch (error) {
      debugPrint(
        '[RepositoryMetadataStore] drop invalid snapshot data repo=$repositoryId error=$error',
      );
      await removeRepositorySnapshotData(repositoryId);
      return null;
    }
  }

  @Deprecated('Use getRepositorySnapshotData instead.')
  Future<StoredRepositorySnapshotData?> getRepositorySnapshotCache(
    String repositoryId,
  ) {
    return getRepositorySnapshotData(repositoryId);
  }

  Future<void> upsertRepositorySnapshotData(
    String repositoryId,
    List<String> snapshotIds,
    List<SnapshotSummary> summaries,
  ) async {
    final fingerprint = snapshotIdsFingerprint(snapshotIds);
    final stats = buildStats(summaries);
    final now = DateTime.now().millisecondsSinceEpoch;
    await _database
        .into(_database.repositorySnapshotRecords)
        .insertOnConflictUpdate(
          RepositorySnapshotRecordsCompanion.insert(
            repositoryId: repositoryId,
            snapshotIdsFingerprint: fingerprint,
            summariesJson: jsonEncode(
              summaries.map((summary) => summary.toJson()).toList(),
            ),
            statsJson: jsonEncode({
              'totalSnapshots': stats.totalSnapshots,
              'totalSizeGB': stats.totalSizeGB,
              'daysSinceLastBackup': stats.daysSinceLastBackup,
            }),
            lastFetchedAt: now,
            lastValidatedAt: now,
          ),
        );
  }

  @Deprecated('Use upsertRepositorySnapshotData instead.')
  Future<void> putRepositorySnapshotCache(
    String repositoryId,
    List<String> snapshotIds,
    List<SnapshotSummary> summaries,
  ) {
    return upsertRepositorySnapshotData(repositoryId, snapshotIds, summaries);
  }

  Future<void> markRepositorySnapshotDataCurrent(String repositoryId) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await (_database.update(_database.repositorySnapshotRecords)
          ..where((table) => table.repositoryId.equals(repositoryId)))
        .write(
          RepositorySnapshotRecordsCompanion(lastValidatedAt: drift.Value(now)),
        );
  }

  Future<void> removeRepositorySnapshotData(String repositoryId) async {
    await (_database.delete(_database.repositorySnapshotRecords)
          ..where((table) => table.repositoryId.equals(repositoryId)))
        .go();
  }

  @Deprecated('Use removeRepositorySnapshotData instead.')
  Future<void> invalidateRepositorySnapshotCache(String repositoryId) {
    return removeRepositorySnapshotData(repositoryId);
  }

  Future<List<Map<String, dynamic>>?> readDirectoryEntries(
    String repositoryId,
    String snapshotId,
    String path,
  ) async {
    final normalizedPath = _normalizePath(path);
    final row =
        await (_database.select(_database.snapshotDirectoryRecords)
              ..where((table) => table.repositoryId.equals(repositoryId))
              ..where((table) => table.snapshotId.equals(snapshotId))
              ..where((table) => table.path.equals(normalizedPath)))
            .getSingleOrNull();
    if (row == null) {
      return null;
    }

    try {
      final decoded = jsonDecode(row.entriesJson) as List<dynamic>;
      return decoded
          .map((entry) => Map<String, dynamic>.from(entry as Map))
          .toList();
    } catch (error) {
      debugPrint(
        '[RepositoryMetadataStore] drop invalid directory data repo=$repositoryId snapshot=$snapshotId path=$normalizedPath error=$error',
      );
      await removeDirectoryEntries(
        repositoryId,
        snapshotId,
        normalizedPath,
        includeDescendants: false,
      );
      return null;
    }
  }

  Future<void> writeDirectoryEntries(
    String repositoryId,
    String snapshotId,
    String path,
    List<Map<String, dynamic>> entries,
  ) async {
    final normalizedPath = _normalizePath(path);
    final now = DateTime.now().millisecondsSinceEpoch;
    await _database
        .into(_database.snapshotDirectoryRecords)
        .insertOnConflictUpdate(
          SnapshotDirectoryRecordsCompanion.insert(
            repositoryId: repositoryId,
            snapshotId: snapshotId,
            path: normalizedPath,
            entriesJson: jsonEncode(entries),
            lastFetchedAt: now,
          ),
        );
  }

  Future<void> writeDirectoryEntriesBatch(
    String repositoryId,
    String snapshotId,
    Map<String, List<Map<String, dynamic>>> entriesByPath,
  ) async {
    if (entriesByPath.isEmpty) {
      return;
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    await _database.batch((batch) {
      for (final entry in entriesByPath.entries) {
        batch.insert(
          _database.snapshotDirectoryRecords,
          SnapshotDirectoryRecordsCompanion.insert(
            repositoryId: repositoryId,
            snapshotId: snapshotId,
            path: _normalizePath(entry.key),
            entriesJson: jsonEncode(entry.value),
            lastFetchedAt: now,
          ),
          mode: drift.InsertMode.insertOrReplace,
        );
      }
    });
  }

  Future<void> removeDirectoryEntries(
    String repositoryId,
    String snapshotId,
    String path, {
    bool includeDescendants = true,
  }) async {
    final normalizedPath = _normalizePath(path);
    await (_database.delete(_database.snapshotDirectoryRecords)
          ..where((table) => table.repositoryId.equals(repositoryId))
          ..where((table) => table.snapshotId.equals(snapshotId))
          ..where(
            (table) => includeDescendants
                ? table.path.equals(normalizedPath) |
                      table.path.like(
                        '${_escapeLike(normalizedPath)}/%',
                        escapeChar: r'\\',
                      )
                : table.path.equals(normalizedPath),
          ))
        .go();
  }

  Future<void> pruneSnapshotDirectoryEntries(
    String repositoryId,
    Iterable<String> activeSnapshotIds,
  ) async {
    final ids =
        activeSnapshotIds
            .map((id) => id.trim())
            .where((id) => id.isNotEmpty)
            .toSet();
    await (_database.delete(_database.snapshotDirectoryRecords)
          ..where((table) => table.repositoryId.equals(repositoryId))
          ..where(
            (table) => ids.isEmpty
                ? const drift.Constant(true)
                : table.snapshotId.isNotIn(ids),
          ))
        .go();
  }

  String _normalizePath(String path) {
    final trimmed = path.trim();
    if (trimmed.isEmpty || trimmed == '/') {
      return '/';
    }
    final segments = trimmed.split('/').where((segment) => segment.isNotEmpty);
    return '/${segments.join('/')}';
  }

  String _escapeLike(String value) {
    return value
        .replaceAll(r'\', r'\\')
        .replaceAll('%', r'\%')
        .replaceAll('_', r'\_');
  }
}

@Deprecated('Use RepositoryMetadataStore instead.')
typedef RepositoryMetadataCacheService = RepositoryMetadataStore;
