import 'dart:convert';

import 'package:drift/drift.dart' as drift;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../domain/snapshot_summary.dart';

final repositoryMetadataStoreProvider = Provider<RepositoryMetadataStore>((
  ref,
) {
  return RepositoryMetadataStore(ref.watch(appDatabaseProvider));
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

const _emptyDirectoryEntriesJson = '[]';

class StoredDirectoryEntries {
  final String treeId;
  final List<Map<String, dynamic>> entries;

  /// Entries already encoded as JSON (for example in a background isolate);
  /// takes precedence over [entries].
  final String? entriesJson;

  const StoredDirectoryEntries({
    required this.treeId,
    this.entries = const [],
    this.entriesJson,
  });

  String get encodedEntries => entriesJson ?? jsonEncode(entries);
}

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
      totalSizeBytes: 0,
      daysSinceLastBackup: daysSinceLastBackup,
      lastBackupTime: summaries.isEmpty ? null : summaries.first.time,
      statsLoaded: false,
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
          totalSizeBytes: (rawStats['totalSizeBytes'] as num?)?.toInt() ?? 0,
          daysSinceLastBackup:
              (rawStats['daysSinceLastBackup'] as num?)?.toInt() ??
              buildStats(summaries).daysSinceLastBackup,
          lastBackupTime:
              DateTime.tryParse(rawStats['lastBackupTime'] as String? ?? '') ??
              (summaries.isEmpty ? null : summaries.first.time),
          totalFileCount: (rawStats['totalFileCount'] as num?)?.toInt() ?? 0,
          compressionSpaceSaving:
              (rawStats['compressionSpaceSaving'] as num?)?.toDouble() ?? 0.0,
          compressionRatio:
              (rawStats['compressionRatio'] as num?)?.toDouble() ?? 0.0,
          statsLoaded: (rawStats['totalSizeBytes'] as num? ?? 0) > 0,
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

  Future<void> upsertRepositorySnapshotData(
    String repositoryId,
    List<String> snapshotIds,
    List<SnapshotSummary> summaries,
  ) async {
    final fingerprint = snapshotIdsFingerprint(snapshotIds);
    final stats = buildStats(summaries);
    final now = DateTime.now().millisecondsSinceEpoch;

    // Preserve any real stats that were previously loaded from Go FFI.
    final existing = await getRepositorySnapshotData(repositoryId);
    final mergedStats = (existing != null && existing.stats.statsLoaded)
        ? existing.stats.copyWith(
            totalSnapshots: stats.totalSnapshots,
            daysSinceLastBackup: stats.daysSinceLastBackup,
            lastBackupTime: stats.lastBackupTime,
          )
        : stats;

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
              'totalSnapshots': mergedStats.totalSnapshots,
              'totalSizeBytes': mergedStats.totalSizeBytes,
              'daysSinceLastBackup': mergedStats.daysSinceLastBackup,
              'lastBackupTime': mergedStats.lastBackupTime?.toIso8601String(),
              'totalFileCount': mergedStats.totalFileCount,
              'compressionSpaceSaving': mergedStats.compressionSpaceSaving,
              'compressionRatio': mergedStats.compressionRatio,
            }),
            lastFetchedAt: now,
            lastValidatedAt: now,
          ),
        );
  }

  /// Appends a single new snapshot to the store without a full re-fetch.
  ///
  /// Called right after a successful backup while the FFI connection is still
  /// open. The store is the source of truth — we mutate it in-place so the
  /// next provider reload sees the updated fingerprint and returns from the
  /// store without any additional network calls.
  Future<void> appendSnapshotToStore(
    String repositoryId,
    String newSnapshotId,
    SnapshotSummary newSummary,
  ) async {
    final existing = await getRepositorySnapshotData(repositoryId);
    final now = DateTime.now().millisecondsSinceEpoch;

    final updatedSummaries = <SnapshotSummary>[newSummary];
    final existingIds = <String>[];

    if (existing != null) {
      updatedSummaries.addAll(existing.summaries);
      try {
        final ids = (jsonDecode(existing.snapshotIdsFingerprint) as List)
            .whereType<String>()
            .toList();
        existingIds.addAll(ids);
      } catch (_) {}
    }

    if (!existingIds.contains(newSnapshotId)) {
      existingIds.add(newSnapshotId);
    }

    updatedSummaries.sort((a, b) => b.time.compareTo(a.time));
    final fingerprint = snapshotIdsFingerprint(existingIds);

    // Preserve real stats but update snapshot count and recency.
    final mergedStats = (existing != null && existing.stats.statsLoaded)
        ? existing.stats.copyWith(
            totalSnapshots: updatedSummaries.length,
            daysSinceLastBackup: 0,
            lastBackupTime: updatedSummaries.isEmpty
                ? null
                : updatedSummaries.first.time,
          )
        : buildStats(updatedSummaries);

    await _database
        .into(_database.repositorySnapshotRecords)
        .insertOnConflictUpdate(
          RepositorySnapshotRecordsCompanion.insert(
            repositoryId: repositoryId,
            snapshotIdsFingerprint: fingerprint,
            summariesJson: jsonEncode(
              updatedSummaries.map((s) => s.toJson()).toList(),
            ),
            statsJson: jsonEncode({
              'totalSnapshots': mergedStats.totalSnapshots,
              'totalSizeBytes': mergedStats.totalSizeBytes,
              'daysSinceLastBackup': mergedStats.daysSinceLastBackup,
              'lastBackupTime': mergedStats.lastBackupTime?.toIso8601String(),
              'totalFileCount': mergedStats.totalFileCount,
              'compressionSpaceSaving': mergedStats.compressionSpaceSaving,
              'compressionRatio': mergedStats.compressionRatio,
            }),
            lastFetchedAt: now,
            lastValidatedAt: now,
          ),
        );
  }

  Future<void> markRepositorySnapshotDataCurrent(String repositoryId) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await (_database.update(
      _database.repositorySnapshotRecords,
    )..where((table) => table.repositoryId.equals(repositoryId))).write(
      RepositorySnapshotRecordsCompanion(lastValidatedAt: drift.Value(now)),
    );
  }

  Future<void> removeRepositorySnapshotData(String repositoryId) async {
    await (_database.delete(
      _database.repositorySnapshotRecords,
    )..where((table) => table.repositoryId.equals(repositoryId))).go();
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
      final normalizedTreeId = row.treeId?.trim();
      if (normalizedTreeId != null && normalizedTreeId.isNotEmpty) {
        final treeRow =
            await (_database.select(_database.snapshotDirectoryTrees)
                  ..where((table) => table.repositoryId.equals(repositoryId))
                  ..where((table) => table.treeId.equals(normalizedTreeId)))
                .getSingleOrNull();
        if (treeRow == null) {
          debugPrint(
            '[RepositoryMetadataStore] missing directory tree repo=$repositoryId snapshot=$snapshotId path=$normalizedPath tree=$normalizedTreeId',
          );
          await removeDirectoryEntries(
            repositoryId,
            snapshotId,
            normalizedPath,
            includeDescendants: false,
          );
          return null;
        }
        return _decodeDirectoryEntriesJson(treeRow.entriesJson);
      }

      return _decodeDirectoryEntriesJson(row.entriesJson);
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
    List<Map<String, dynamic>> entries, {
    String? treeId,
  }) async {
    final normalizedPath = _normalizePath(path);
    final now = DateTime.now().millisecondsSinceEpoch;
    final resolvedTreeId = _resolveTreeId(treeId, entries);
    await _database.batch((batch) {
      if (resolvedTreeId != null) {
        batch.insert(
          _database.snapshotDirectoryTrees,
          SnapshotDirectoryTreesCompanion.insert(
            repositoryId: repositoryId,
            treeId: resolvedTreeId,
            entriesJson: jsonEncode(entries),
            lastFetchedAt: now,
          ),
          mode: drift.InsertMode.insertOrIgnore,
        );
      }

      batch.insert(
        _database.snapshotDirectoryRecords,
        SnapshotDirectoryRecordsCompanion.insert(
          repositoryId: repositoryId,
          snapshotId: snapshotId,
          path: normalizedPath,
          treeId: resolvedTreeId == null
              ? const drift.Value.absent()
              : drift.Value(resolvedTreeId),
          entriesJson: resolvedTreeId == null
              ? jsonEncode(entries)
              : _emptyDirectoryEntriesJson,
          lastFetchedAt: now,
        ),
        mode: drift.InsertMode.insertOrReplace,
      );
    });
  }

  Future<void> writeDirectoryEntriesBatch(
    String repositoryId,
    String snapshotId,
    Map<String, StoredDirectoryEntries> entriesByPath,
  ) async {
    if (entriesByPath.isEmpty) {
      return;
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    // Trees are immutable and shared by identical directories (and across
    // snapshots): insert and encode each tree once per batch.
    final writtenTrees = <String>{};
    await _database.batch((batch) {
      for (final entry in entriesByPath.entries) {
        final normalizedTreeId = entry.value.treeId.trim();
        if (normalizedTreeId.isEmpty) {
          continue;
        }

        // An empty payload means the tree is already stored (or will be
        // listed live): write only the path record.
        final encodedEntries = entry.value.encodedEntries;
        if (encodedEntries.isNotEmpty && writtenTrees.add(normalizedTreeId)) {
          batch.insert(
            _database.snapshotDirectoryTrees,
            SnapshotDirectoryTreesCompanion.insert(
              repositoryId: repositoryId,
              treeId: normalizedTreeId,
              entriesJson: encodedEntries,
              lastFetchedAt: now,
            ),
            mode: drift.InsertMode.insertOrIgnore,
          );
        }

        batch.insert(
          _database.snapshotDirectoryRecords,
          SnapshotDirectoryRecordsCompanion.insert(
            repositoryId: repositoryId,
            snapshotId: snapshotId,
            path: _normalizePath(entry.key),
            treeId: drift.Value(normalizedTreeId),
            entriesJson: _emptyDirectoryEntriesJson,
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
    final removedTreeIds = await _collectDirectoryTreeIdsForPathRemoval(
      repositoryId,
      snapshotId,
      normalizedPath,
      includeDescendants: includeDescendants,
    );
    await (_database.delete(_database.snapshotDirectoryRecords)
          ..where((table) => table.repositoryId.equals(repositoryId))
          ..where((table) => table.snapshotId.equals(snapshotId))
          ..where(
            (table) => includeDescendants
                ? table.path.equals(normalizedPath) |
                      table.path.like(
                        '${_escapeLike(normalizedPath)}/%',
                        escapeChar: '\\',
                      )
                : table.path.equals(normalizedPath),
          ))
        .go();
    await _deleteUnreferencedDirectoryTrees(repositoryId, removedTreeIds);
  }

  Future<void> pruneSnapshotDirectoryEntries(
    String repositoryId,
    Iterable<String> activeSnapshotIds,
  ) async {
    final ids = activeSnapshotIds
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toSet();
    final removedTreeIds = await _collectDirectoryTreeIdsForSnapshotPrune(
      repositoryId,
      ids,
    );
    await (_database.delete(_database.snapshotDirectoryRecords)
          ..where((table) => table.repositoryId.equals(repositoryId))
          ..where(
            (table) => ids.isEmpty
                ? const drift.Constant(true)
                : table.snapshotId.isNotIn(ids),
          ))
        .go();
    await _deleteUnreferencedDirectoryTrees(repositoryId, removedTreeIds);
  }

  Future<Set<String>> _collectDirectoryTreeIdsForPathRemoval(
    String repositoryId,
    String snapshotId,
    String normalizedPath, {
    required bool includeDescendants,
  }) async {
    final rows =
        await (_database.select(_database.snapshotDirectoryRecords)
              ..where((table) => table.repositoryId.equals(repositoryId))
              ..where((table) => table.snapshotId.equals(snapshotId))
              ..where(
                (table) => includeDescendants
                    ? table.path.equals(normalizedPath) |
                          table.path.like(
                            '${_escapeLike(normalizedPath)}/%',
                            escapeChar: '\\',
                          )
                    : table.path.equals(normalizedPath),
              ))
            .get();

    return rows
        .map((row) => row.treeId?.trim())
        .whereType<String>()
        .where((treeId) => treeId.isNotEmpty)
        .toSet();
  }

  Future<Set<String>> _collectDirectoryTreeIdsForSnapshotPrune(
    String repositoryId,
    Set<String> activeSnapshotIds,
  ) async {
    final rows =
        await (_database.select(_database.snapshotDirectoryRecords)
              ..where((table) => table.repositoryId.equals(repositoryId))
              ..where(
                (table) => activeSnapshotIds.isEmpty
                    ? const drift.Constant(true)
                    : table.snapshotId.isNotIn(activeSnapshotIds),
              ))
            .get();

    return rows
        .map((row) => row.treeId?.trim())
        .whereType<String>()
        .where((treeId) => treeId.isNotEmpty)
        .toSet();
  }

  Future<void> _deleteUnreferencedDirectoryTrees(
    String repositoryId,
    Set<String> candidateTreeIds,
  ) async {
    if (candidateTreeIds.isEmpty) {
      return;
    }

    final referencedRows =
        await (_database.selectOnly(_database.snapshotDirectoryRecords)
              ..addColumns([_database.snapshotDirectoryRecords.treeId])
              ..where(
                _database.snapshotDirectoryRecords.repositoryId.equals(
                  repositoryId,
                ),
              )
              ..where(
                _database.snapshotDirectoryRecords.treeId.isIn(
                  candidateTreeIds,
                ),
              ))
            .get();

    final referencedTreeIds = referencedRows
        .map(
          (row) => row.read(_database.snapshotDirectoryRecords.treeId)?.trim(),
        )
        .whereType<String>()
        .where((treeId) => treeId.isNotEmpty)
        .toSet();

    final orphanedTreeIds = candidateTreeIds.difference(referencedTreeIds);
    if (orphanedTreeIds.isEmpty) {
      return;
    }

    await (_database.delete(_database.snapshotDirectoryTrees)
          ..where((table) => table.repositoryId.equals(repositoryId))
          ..where((table) => table.treeId.isIn(orphanedTreeIds)))
        .go();
  }

  String? _resolveTreeId(
    String? explicitTreeId,
    List<Map<String, dynamic>> entries,
  ) {
    final normalizedExplicit = explicitTreeId?.trim();
    if (normalizedExplicit != null && normalizedExplicit.isNotEmpty) {
      return normalizedExplicit;
    }

    for (final entry in entries) {
      final parentTreeId = (entry['_parent_tree_id'] as String?)?.trim();
      if (parentTreeId != null && parentTreeId.isNotEmpty) {
        return parentTreeId;
      }
    }

    return null;
  }

  List<Map<String, dynamic>> _decodeDirectoryEntriesJson(String rawJson) {
    final decoded = jsonDecode(rawJson) as List<dynamic>;
    return decoded
        .map((entry) => Map<String, dynamic>.from(entry as Map))
        .toList();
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

  // ---------------------------------------------------------------------------
  // Repository-level stats (separate from snapshot summaries)
  // ---------------------------------------------------------------------------

  /// Returns cached repository stats, or null if not yet computed.
  Future<DashboardStats?> getRepositoryStats(String repositoryId) async {
    final row = await (_database.select(
      _database.repositoryStatsRecords,
    )..where((t) => t.repositoryId.equals(repositoryId))).getSingleOrNull();
    if (row == null) return null;
    return DashboardStats(
      // Snapshot count will be merged by the caller.
      totalSnapshots: 0,
      totalSizeBytes: row.totalSizeBytes,
      daysSinceLastBackup: -1,
      totalFileCount: row.totalFileCount,
      compressionSpaceSaving: row.compressionSpaceSaving,
      compressionRatio: row.compressionRatio,
      statsLoaded: true,
    );
  }

  /// Persists stats returned from [RcloneGetRepoStatsByBackup] to SQLite.
  Future<void> upsertRepositoryStats(
    String repositoryId,
    Map<String, dynamic> statsData,
  ) async {
    final totalSizeBytes =
        (statsData['total_size_bytes'] as num?)?.toInt() ?? 0;
    final totalFileCount =
        (statsData['total_file_count'] as num?)?.toInt() ?? 0;
    final totalBlobCount =
        (statsData['total_blob_count'] as num?)?.toInt() ?? 0;
    final snapshotsCount = (statsData['snapshots_count'] as num?)?.toInt() ?? 0;
    final totalUncompressedSizeBytes =
        (statsData['total_uncompressed_size_bytes'] as num?)?.toInt() ?? 0;
    final compressionSpaceSaving =
        (statsData['compression_space_saving'] as num?)?.toDouble() ?? 0.0;
    final compressionRatio =
        (statsData['compression_ratio'] as num?)?.toDouble() ?? 0.0;
    final now = DateTime.now().millisecondsSinceEpoch;

    await _database
        .into(_database.repositoryStatsRecords)
        .insertOnConflictUpdate(
          RepositoryStatsRecordsCompanion.insert(
            repositoryId: repositoryId,
            totalSizeBytes: drift.Value(totalSizeBytes),
            totalFileCount: drift.Value(totalFileCount),
            totalBlobCount: drift.Value(totalBlobCount),
            snapshotsCount: drift.Value(snapshotsCount),
            totalUncompressedSizeBytes: drift.Value(totalUncompressedSizeBytes),
            compressionSpaceSaving: drift.Value(compressionSpaceSaving),
            compressionRatio: drift.Value(compressionRatio),
            fetchedAt: now,
          ),
        );

    // Also update the statsJson in the snapshot summary record so both are
    // consistent and callers reading snapshot data see real stats.
    await _updateSnapshotRecordStats(
      repositoryId,
      totalSizeBytes: totalSizeBytes,
      totalFileCount: totalFileCount,
      compressionSpaceSaving: compressionSpaceSaving,
      compressionRatio: compressionRatio,
    );
  }

  /// Removes stored stats for a repository (e.g. on prune/forget operations).
  Future<void> removeRepositoryStats(String repositoryId) async {
    await (_database.delete(
      _database.repositoryStatsRecords,
    )..where((t) => t.repositoryId.equals(repositoryId))).go();
  }

  /// Updates the stats store in-place after a successful backup so the
  /// provider can return the updated values without a full FFI recomputation.
  ///
  /// [dataAddedBytes] is the packed-size delta returned by the backup result.
  /// The snapshot count is incremented by 1. If no stats row exists yet the
  /// call is a no-op; the full stats will be computed on first load.
  Future<void> incrementStatsAfterBackup(
    String repositoryId, {
    required int dataAddedBytes,
  }) async {
    final row = await (_database.select(
      _database.repositoryStatsRecords,
    )..where((t) => t.repositoryId.equals(repositoryId))).getSingleOrNull();
    if (row == null) return;

    final newTotalSize = row.totalSizeBytes + dataAddedBytes;
    final newSnapshotCount = row.snapshotsCount + 1;
    final now = DateTime.now().millisecondsSinceEpoch;

    await (_database.update(
      _database.repositoryStatsRecords,
    )..where((t) => t.repositoryId.equals(repositoryId))).write(
      RepositoryStatsRecordsCompanion(
        totalSizeBytes: drift.Value(newTotalSize),
        snapshotsCount: drift.Value(newSnapshotCount),
        fetchedAt: drift.Value(now),
      ),
    );

    // Keep the snapshot record's statsJson in sync.
    await _updateSnapshotRecordStats(
      repositoryId,
      totalSizeBytes: newTotalSize,
      totalFileCount: row.totalFileCount,
      compressionSpaceSaving: row.compressionSpaceSaving,
      compressionRatio: row.compressionRatio,
    );
  }

  /// Patches the statsJson field inside the snapshot summary record so it
  /// includes real storage stats without requiring a full snapshot refresh.
  Future<void> _updateSnapshotRecordStats(
    String repositoryId, {
    required int totalSizeBytes,
    required int totalFileCount,
    required double compressionSpaceSaving,
    required double compressionRatio,
  }) async {
    final row = await (_database.select(
      _database.repositorySnapshotRecords,
    )..where((t) => t.repositoryId.equals(repositoryId))).getSingleOrNull();
    if (row == null) return;

    try {
      final existing = Map<String, dynamic>.from(
        jsonDecode(row.statsJson) as Map,
      );
      existing['totalSizeBytes'] = totalSizeBytes;
      existing['totalFileCount'] = totalFileCount;
      existing['compressionSpaceSaving'] = compressionSpaceSaving;
      existing['compressionRatio'] = compressionRatio;
      await (_database.update(
        _database.repositorySnapshotRecords,
      )..where((t) => t.repositoryId.equals(repositoryId))).write(
        RepositorySnapshotRecordsCompanion(
          statsJson: drift.Value(jsonEncode(existing)),
        ),
      );
    } catch (_) {}
  }
}
