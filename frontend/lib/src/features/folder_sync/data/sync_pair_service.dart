import 'dart:convert';

import 'package:drift/drift.dart' as drift;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/database/app_database.dart';
import '../../../core/ignore/exclude_rules.dart';
import '../domain/sync_conflict.dart';
import '../domain/sync_endpoint.dart';
import '../domain/sync_enums.dart';
import '../domain/sync_pair.dart';
import '../domain/sync_run.dart';

part 'sync_pair_service.g.dart';

/// Persists working-folder sync pairs, runs and conflicts.
///
/// JSON columns are decoded defensively: malformed payloads and enum values
/// degrade to empty lists or defaults so one bad row cannot break a listing.
class SyncPairTombstone {
  const SyncPairTombstone({required this.id, required this.deletedAt});

  final String id;
  final DateTime deletedAt;
}

class SyncPairService {
  final AppDatabase _database;

  SyncPairService(this._database);

  /// The engine keeps the copy behind a pinned folder as a pair of its own in
  /// the same table; its ID starts with this. It is not one of the person's
  /// pairs, so the lists leave it out.
  static const hiddenPairPrefix = 'pin-';

  static bool isHidden(String pairId) => pairId.startsWith(hiddenPairPrefix);

  static drift.Expression<bool> _notHidden($SyncPairsTable table) =>
      table.id.like('$hiddenPairPrefix%').not();

  Future<List<SyncPair>> forRepository(String repositoryId) async {
    final rows =
        await (_database.select(_database.syncPairs)
              ..where((table) => table.repositoryId.equals(repositoryId))
              ..orderBy([
                (table) => drift.OrderingTerm(expression: table.createdAt),
              ]))
            .get();
    return _mapPairs(rows);
  }

  Future<List<SyncPair>> all() async {
    final rows =
        await (_database.select(_database.syncPairs)
              ..where(_notHidden)
              ..orderBy([
                (table) => drift.OrderingTerm(expression: table.createdAt),
              ]))
            .get();
    return _mapPairs(rows);
  }

  Future<List<SyncPair>> enabledPairs() async {
    final rows =
        await (_database.select(_database.syncPairs)
              ..where((table) => table.enabled.equals(true))
              ..where(_notHidden)
              ..orderBy([
                (table) => drift.OrderingTerm(expression: table.createdAt),
              ]))
            .get();
    return _mapPairs(rows);
  }

  Future<SyncPair?> get(String id) async {
    final row =
        await (_database.select(_database.syncPairs)
              ..where((table) => table.id.equals(id))
              ..limit(1))
            .getSingleOrNull();
    return row == null ? null : _mapPair(row);
  }

  /// Inserts or updates [pair], preserving the original `createdAt` value.
  Future<void> save(SyncPair pair) async {
    final tombstone = await (_database.select(
      _database.syncPairTombstones,
    )..where((table) => table.id.equals(pair.id))).getSingleOrNull();
    if (tombstone != null) {
      if (pair.updatedAt.millisecondsSinceEpoch <= tombstone.deletedAt) {
        // A stale run or cloud payload must not resurrect a deleted pair.
        return;
      }
      await (_database.delete(
        _database.syncPairTombstones,
      )..where((table) => table.id.equals(pair.id))).go();
    }
    final existing = await get(pair.id);
    final effective = existing == null
        ? pair
        : pair.copyWith(createdAt: existing.createdAt);
    await _database
        .into(_database.syncPairs)
        .insertOnConflictUpdate(_toPairCompanion(effective));
  }

  /// Stores how a run left the pair. The person's own settings are not
  /// touched, so an edit made while it ran stays.
  Future<void> updateRunState(
    String pairId,
    SyncPairStatus status, {
    String? lastRunId,
    bool? needsResync,
  }) async {
    await (_database.update(
      _database.syncPairs,
    )..where((table) => table.id.equals(pairId))).write(
      SyncPairsCompanion(
        status: drift.Value(status.wireValue),
        lastRunId: drift.Value.absentIfNull(lastRunId),
        needsResync: drift.Value.absentIfNull(needsResync),
      ),
    );
  }

  /// Closes the runs of a pair that ended without a word: the app was killed
  /// or the device lost power. The pair can run again after it.
  Future<void> settleKilledRuns(String pairId) async {
    final now = DateTime.now();
    final cutoff = now.subtract(SyncRun.heartbeatLimit).millisecondsSinceEpoch;
    await _database.transaction(() async {
      await (_database.update(_database.syncRuns)..where(
            (table) =>
                table.pairId.equals(pairId) &
                table.status.equals(SyncRunStatus.running.wireValue) &
                drift
                    .coalesce([table.heartbeatAt, table.startedAt])
                    .isSmallerOrEqualValue(cutoff),
          ))
          .write(
            SyncRunsCompanion(
              status: drift.Value(SyncRunStatus.interrupted.wireValue),
              finishedAt: drift.Value(now.millisecondsSinceEpoch),
            ),
          );
      if ((await runningRuns(pairId: pairId)).isNotEmpty) return;
      await (_database.update(_database.syncPairs)..where(
            (table) =>
                table.id.equals(pairId) &
                table.status.isIn([
                  SyncPairStatus.syncing.wireValue,
                  SyncPairStatus.scanning.wireValue,
                ]),
          ))
          .write(
            SyncPairsCompanion(
              status: drift.Value(SyncPairStatus.idle.wireValue),
            ),
          );
    });
  }

  /// Deletes the pair and all runs and conflicts that belong to it.
  Future<void> delete(String id, {DateTime? deletedAt}) async {
    await _database.transaction(() async {
      await (_database.delete(
        _database.syncConflicts,
      )..where((table) => table.pairId.equals(id))).go();
      await (_database.delete(
        _database.syncRuns,
      )..where((table) => table.pairId.equals(id))).go();
      await (_database.delete(
        _database.syncPairs,
      )..where((table) => table.id.equals(id))).go();
      await _database
          .into(_database.syncPairTombstones)
          .insertOnConflictUpdate(
            SyncPairTombstonesCompanion.insert(
              id: id,
              deletedAt: (deletedAt ?? DateTime.now()).millisecondsSinceEpoch,
            ),
          );
    });
  }

  /// Removes tombstones older than [olderThan]. Returns the number deleted.
  Future<int> pruneTombstones({
    Duration olderThan = const Duration(days: 90),
  }) async {
    final cutoff = DateTime.now().subtract(olderThan).millisecondsSinceEpoch;
    return (_database.delete(
      _database.syncPairTombstones,
    )..where((table) => table.deletedAt.isSmallerThanValue(cutoff))).go();
  }

  Future<List<SyncPairTombstone>> tombstones() async {
    final rows = await _database.select(_database.syncPairTombstones).get();
    return [
      for (final row in rows)
        SyncPairTombstone(
          id: row.id,
          deletedAt: DateTime.fromMillisecondsSinceEpoch(row.deletedAt),
        ),
    ];
  }

  Stream<List<SyncPair>> watchForRepository(String repositoryId) {
    return (_database.select(_database.syncPairs)
          ..where((table) => table.repositoryId.equals(repositoryId))
          ..orderBy([
            (table) => drift.OrderingTerm(expression: table.createdAt),
          ]))
        .watch()
        .map(_mapPairs);
  }

  Future<SyncRun?> latestRun(String pairId) async {
    final row =
        await (_database.select(_database.syncRuns)
              ..where((table) => table.pairId.equals(pairId))
              ..orderBy([
                (table) => drift.OrderingTerm(
                  expression: table.startedAt,
                  mode: drift.OrderingMode.desc,
                ),
              ])
              ..limit(1))
            .getSingleOrNull();
    return row == null ? null : _mapRun(row);
  }

  Future<List<SyncRun>> runs(String pairId, {int limit = 50}) async {
    final rows =
        await (_database.select(_database.syncRuns)
              ..where((table) => table.pairId.equals(pairId))
              ..orderBy([
                (table) => drift.OrderingTerm(
                  expression: table.startedAt,
                  mode: drift.OrderingMode.desc,
                ),
              ])
              ..limit(limit))
            .get();
    return rows.map(_mapRun).toList(growable: false);
  }

  /// The newest runs of every pair, newest first (Sync activity).
  Future<List<SyncRun>> recentRuns({
    int limit = 50,
    Iterable<String>? pairIds,
  }) async {
    final rows =
        await (_database.select(_database.syncRuns)
              ..where(
                (table) =>
                    table.pairId.like('$hiddenPairPrefix%').not() &
                    (pairIds == null
                        ? const drift.Constant(true)
                        : table.pairId.isIn(pairIds)),
              )
              ..orderBy([
                (table) => drift.OrderingTerm(
                  expression: table.startedAt,
                  mode: drift.OrderingMode.desc,
                ),
              ])
              ..limit(limit))
            .get();
    return rows.map(_mapRun).toList(growable: false);
  }

  /// The runs stored as running, of one pair or of all.
  Future<List<SyncRun>> runningRuns({String? pairId}) async {
    final query = _database.select(_database.syncRuns)
      ..where((table) => table.status.equals(SyncRunStatus.running.wireValue));
    if (pairId != null) {
      query.where((table) => table.pairId.equals(pairId));
    }
    return (await query.get()).map(_mapRun).toList(growable: false);
  }

  Future<bool> _isDeleted(String pairId) async =>
      await (_database.select(
        _database.syncPairTombstones,
      )..where((table) => table.id.equals(pairId))).getSingleOrNull() !=
      null;

  /// Saves [run], unless its pair was deleted meanwhile.
  Future<void> saveRun(SyncRun run) async {
    if (await _isDeleted(run.pairId)) return;
    await _database
        .into(_database.syncRuns)
        .insertOnConflictUpdate(_toRunCompanion(run));
  }

  /// Minimal status update; omitted optional values are left untouched.
  Future<void> updateRunStatus(
    String runId,
    SyncRunStatus status, {
    DateTime? finishedAt,
    DateTime? heartbeatAt,
    String? errorMessage,
  }) async {
    final companion = SyncRunsCompanion(
      status: drift.Value(status.wireValue),
      finishedAt: finishedAt == null
          ? const drift.Value.absent()
          : drift.Value(finishedAt.millisecondsSinceEpoch),
      heartbeatAt: heartbeatAt == null
          ? const drift.Value.absent()
          : drift.Value(heartbeatAt.millisecondsSinceEpoch),
      errorMessage: errorMessage == null
          ? const drift.Value.absent()
          : drift.Value(errorMessage),
    );
    await (_database.update(
      _database.syncRuns,
    )..where((table) => table.id.equals(runId))).write(companion);
  }

  Future<List<SyncConflict>> conflicts(String pairId) async {
    final rows =
        await (_database.select(_database.syncConflicts)
              ..where((table) => table.pairId.equals(pairId))
              ..orderBy([
                (table) => drift.OrderingTerm(expression: table.path),
              ]))
            .get();
    return rows.map(_mapConflict).toList(growable: false);
  }

  Future<void> saveConflict(SyncConflict conflict) async {
    await _database
        .into(_database.syncConflicts)
        .insertOnConflictUpdate(_toConflictCompanion(conflict));
  }

  /// Stores the conflicts of one run, [open], by the file they belong to.
  ///
  /// A dismissed conflict stays dismissed while its newest copy is the same.
  /// Every other unresolved row of these files is closed, and with [complete]
  /// (the run listed both sides) also the rows of files that no longer have
  /// one. Older versions kept a row per copy; [originalOf] names their file.
  Future<void> replaceConflicts(
    String pairId,
    Map<String, SyncConflict> open, {
    required String Function(String path) originalOf,
    required bool complete,
  }) async {
    if (await _isDeleted(pairId)) return;
    await _database.writeTransaction(() async {
      final stored = await conflicts(pairId);
      for (final row in stored) {
        if (row.resolution != 'unresolved') continue;
        final original = originalOf(row.path);
        if (open.containsKey(original)
            ? row.id != open[original]!.id
            : complete) {
          await resolveConflict(row.id, 'resolved');
        }
      }
      for (final entry in open.entries) {
        final dismissed = stored.any(
          (row) =>
              row.resolution == 'dismissed' &&
              row.path == entry.value.path &&
              originalOf(row.path) == entry.key,
        );
        if (!dismissed) await saveConflict(entry.value);
      }
    });
  }

  Future<void> resolveConflict(String conflictId, String resolution) async {
    await (_database.update(
      _database.syncConflicts,
    )..where((table) => table.id.equals(conflictId))).write(
      SyncConflictsCompanion(
        resolution: drift.Value(resolution),
        resolvedAt: drift.Value(DateTime.now().millisecondsSinceEpoch),
      ),
    );
  }

  List<SyncPair> _mapPairs(Iterable<SyncPairRecord> rows) {
    final pairs = <SyncPair>[];
    for (final row in rows) {
      try {
        pairs.add(_mapPair(row));
      } on Object {
        // A corrupt row should not take down the whole listing.
      }
    }
    return pairs;
  }

  SyncPair _mapPair(SyncPairRecord row) {
    return SyncPair(
      id: row.id,
      repositoryId: row.repositoryId,
      name: row.name,
      sources: _decodeEndpoints(row.sourcesJson),
      destinations: _decodeEndpoints(row.destinationsJson),
      mode: SyncMode.fromWire(row.mode),
      enabled: row.enabled,
      includeSourceFolder: row.includeSourceFolder,
      destinationPrefix: row.destinationPrefix,
      filters: _decodeFilters(row.filtersJson),
      excludeRules: ExcludeRules.fromJsonString(row.excludeJson),
      scheduleType: row.scheduleType,
      intervalMinutes: row.intervalMinutes,
      debounceSeconds: row.debounceSeconds,
      conflictPolicy: row.conflictPolicy,
      conflictSuffix: row.conflictSuffix,
      maxDeleteCount: row.maxDeleteCount,
      maxDeletePercent: row.maxDeletePercent,
      trashEnabled: row.trashEnabled,
      trashPath: row.trashPath,
      trashRetentionDays: row.trashRetentionDays,
      encryptionMode: row.encryptionMode,
      cryptKeyId: row.cryptKeyId,
      networkConstraint: row.networkConstraint,
      batteryAware: row.batteryAware,
      chargingOnly: row.chargingOnly,
      status: SyncPairStatus.fromWire(row.status),
      needsResync: row.needsResync,
      lastRunId: row.lastRunId,
      createdAt: _dateTimeFromMs(row.createdAt),
      updatedAt: _dateTimeFromMs(row.updatedAt),
    );
  }

  SyncRun _mapRun(SyncRunRecord row) {
    return SyncRun(
      id: row.id,
      pairId: row.pairId,
      triggerType: row.triggerType,
      mode: SyncMode.fromWire(row.mode),
      dryRun: row.dryRun,
      status: SyncRunStatus.fromWire(row.status),
      startedAt: _dateTimeFromMs(row.startedAt),
      finishedAt: _nullableDateTimeFromMs(row.finishedAt),
      heartbeatAt: _nullableDateTimeFromMs(row.heartbeatAt),
      attempt: row.attempt,
      statsJson: _normalizedJsonObject(row.statsJson),
      errorMessage: row.errorMessage,
      logPath: row.logPath,
    );
  }

  SyncConflict _mapConflict(SyncConflictRecord row) {
    return SyncConflict(
      id: row.id,
      pairId: row.pairId,
      runId: row.runId,
      path: row.path,
      localMetaJson: _normalizedJsonObject(row.localMetaJson),
      remoteMetaJson: _normalizedJsonObject(row.remoteMetaJson),
      resolution: row.resolution,
      resolvedAt: _nullableDateTimeFromMs(row.resolvedAt),
    );
  }

  SyncPairsCompanion _toPairCompanion(SyncPair pair) {
    return SyncPairsCompanion.insert(
      id: pair.id,
      repositoryId: pair.repositoryId,
      name: pair.name,
      sourcesJson: drift.Value(
        _encodeJson(
          pair.sources.map((endpoint) => endpoint.toJson()).toList(),
          '[]',
        ),
      ),
      destinationsJson: drift.Value(
        _encodeJson(
          pair.destinations.map((endpoint) => endpoint.toJson()).toList(),
          '[]',
        ),
      ),
      mode: drift.Value(pair.mode.wireValue),
      enabled: drift.Value(pair.enabled),
      includeSourceFolder: drift.Value(pair.includeSourceFolder),
      destinationPrefix: drift.Value(pair.destinationPrefix),
      filtersJson: drift.Value(_encodeJson(pair.filters, '[]')),
      excludeJson: drift.Value(pair.excludeRules.toJsonString()),
      scheduleType: drift.Value(pair.scheduleType),
      intervalMinutes: drift.Value(pair.intervalMinutes),
      debounceSeconds: drift.Value(pair.debounceSeconds),
      conflictPolicy: drift.Value(pair.conflictPolicy),
      conflictSuffix: drift.Value(pair.conflictSuffix),
      maxDeleteCount: drift.Value(pair.maxDeleteCount),
      maxDeletePercent: drift.Value(pair.maxDeletePercent),
      trashEnabled: drift.Value(pair.trashEnabled),
      trashPath: drift.Value(pair.trashPath),
      trashRetentionDays: drift.Value(pair.trashRetentionDays),
      encryptionMode: drift.Value(pair.encryptionMode),
      cryptKeyId: drift.Value(pair.cryptKeyId),
      networkConstraint: drift.Value(pair.networkConstraint),
      batteryAware: drift.Value(pair.batteryAware),
      chargingOnly: drift.Value(pair.chargingOnly),
      status: drift.Value(pair.status.wireValue),
      needsResync: drift.Value(pair.needsResync),
      lastRunId: drift.Value(pair.lastRunId),
      createdAt: pair.createdAt.millisecondsSinceEpoch,
      updatedAt: pair.updatedAt.millisecondsSinceEpoch,
    );
  }

  SyncRunsCompanion _toRunCompanion(SyncRun run) {
    return SyncRunsCompanion.insert(
      id: run.id,
      pairId: run.pairId,
      triggerType: drift.Value(run.triggerType),
      mode: drift.Value(run.mode.wireValue),
      dryRun: drift.Value(run.dryRun),
      status: drift.Value(run.status.wireValue),
      startedAt: run.startedAt.millisecondsSinceEpoch,
      finishedAt: drift.Value(run.finishedAt?.millisecondsSinceEpoch),
      heartbeatAt: drift.Value(run.heartbeatAt?.millisecondsSinceEpoch),
      attempt: drift.Value(run.attempt),
      statsJson: drift.Value(_normalizedJsonObject(run.statsJson)),
      errorMessage: drift.Value(run.errorMessage),
      logPath: drift.Value(run.logPath),
    );
  }

  SyncConflictsCompanion _toConflictCompanion(SyncConflict conflict) {
    return SyncConflictsCompanion.insert(
      id: conflict.id,
      pairId: conflict.pairId,
      runId: conflict.runId,
      path: conflict.path,
      localMetaJson: drift.Value(_normalizedJsonObject(conflict.localMetaJson)),
      remoteMetaJson: drift.Value(
        _normalizedJsonObject(conflict.remoteMetaJson),
      ),
      resolution: drift.Value(conflict.resolution),
      resolvedAt: drift.Value(conflict.resolvedAt?.millisecondsSinceEpoch),
    );
  }

  List<SyncEndpoint> _decodeEndpoints(String raw) {
    final decoded = _decodeJson(raw);
    if (decoded is! List) return const [];
    final endpoints = <SyncEndpoint>[];
    for (final entry in decoded) {
      if (entry is! Map) continue;
      try {
        endpoints.add(SyncEndpoint.fromJson(Map<String, dynamic>.from(entry)));
      } on Object {
        // Skip malformed endpoints, keep the rest.
      }
    }
    return endpoints;
  }

  List<String> _decodeFilters(String raw) {
    final decoded = _decodeJson(raw);
    if (decoded is! List) return const [];
    return decoded.map((entry) => entry.toString()).toList(growable: false);
  }

  Object? _decodeJson(String raw) {
    if (raw.trim().isEmpty) return null;
    try {
      return jsonDecode(raw);
    } on FormatException {
      return null;
    }
  }

  String _encodeJson(Object? value, String fallback) {
    try {
      return jsonEncode(value);
    } on Object {
      return fallback;
    }
  }

  String _normalizedJsonObject(String raw) {
    final decoded = _decodeJson(raw);
    return decoded is Map ? raw : '{}';
  }

  DateTime _dateTimeFromMs(int milliseconds) {
    try {
      return DateTime.fromMillisecondsSinceEpoch(milliseconds);
    } on Object {
      return DateTime.fromMillisecondsSinceEpoch(0);
    }
  }

  DateTime? _nullableDateTimeFromMs(int? milliseconds) {
    return milliseconds == null ? null : _dateTimeFromMs(milliseconds);
  }
}

@Riverpod(keepAlive: true)
SyncPairService syncPairService(Ref ref) {
  return SyncPairService(ref.watch(appDatabaseProvider));
}
