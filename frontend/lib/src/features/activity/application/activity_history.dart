import 'dart:async';

import 'package:drift/drift.dart' hide Column;
import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/database/app_database.dart';

part 'activity_history.g.dart';

/// Prefix of the per-backup "history cleared at" timestamps in app preferences.
const activityHistoryClearedPrefix = 'activity_history_cleared_at::';

/// How many rows a history [list] reads, newest first. "Show older" adds a
/// step. [list] is a backup ID, or [syncActivityList].
@riverpod
class HistoryLimit extends _$HistoryLimit {
  static const step = 200;

  @override
  int build(String list) => step;

  void showOlder() => state += step;
}

const syncActivityList = 'sync-activity';

/// Per-backup cutoffs set by Activity's Clear history. Entries older than the
/// stored timestamp are hidden on this device; versions are never deleted.
@Riverpod(keepAlive: true)
class ActivityHistoryCuts extends _$ActivityHistoryCuts {
  bool _loaded = false;
  final Set<String> _touched = <String>{};

  @override
  Map<String, DateTime> build() {
    unawaited(_load());
    return const <String, DateTime>{};
  }

  Future<void> _load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final database = ref.read(appDatabaseProvider);
      final rows =
          await (database.select(database.appPreferences)..where(
                (table) => table.key.like('$activityHistoryClearedPrefix%'),
              ))
              .get();
      if (!ref.mounted) return;
      final next = <String, DateTime>{...state};
      var changed = false;
      for (final row in rows) {
        final repositoryId = row.key.substring(
          activityHistoryClearedPrefix.length,
        );
        if (repositoryId.isEmpty || _touched.contains(repositoryId)) continue;
        final millis = int.tryParse(row.value.trim());
        if (millis == null) continue;
        next[repositoryId] = DateTime.fromMillisecondsSinceEpoch(
          millis,
          isUtc: true,
        );
        changed = true;
      }
      if (changed) state = next;
    } on Object catch (error) {
      debugPrint('[ActivityHistoryCuts] load skipped: $error');
    }
  }

  DateTime? cutoffFor(String repositoryId) => state[repositoryId];

  /// Hides entries older than [before] immediately and returns the previous
  /// cutoff so Undo can restore it.
  DateTime? hideOlderThan(String repositoryId, DateTime before) {
    _touched.add(repositoryId);
    final previous = state[repositoryId];
    state = <String, DateTime>{...state, repositoryId: before};
    return previous;
  }

  /// Undoes [hideOlderThan] in memory.
  void restoreCutoff(String repositoryId, DateTime? previous) {
    _touched.add(repositoryId);
    final next = <String, DateTime>{...state};
    if (previous == null) {
      next.remove(repositoryId);
    } else {
      next[repositoryId] = previous;
    }
    state = next;
  }

  /// Persists the cutoff after the Undo window commits.
  Future<void> persist(String repositoryId, DateTime? cutoff) async {
    try {
      final database = ref.read(appDatabaseProvider);
      final key = '$activityHistoryClearedPrefix$repositoryId';
      if (cutoff == null) {
        await (database.delete(
          database.appPreferences,
        )..where((table) => table.key.equals(key))).go();
        return;
      }
      await database
          .into(database.appPreferences)
          .insertOnConflictUpdate(
            AppPreferencesCompanion.insert(
              key: key,
              value: cutoff.toUtc().millisecondsSinceEpoch.toString(),
            ),
          );
    } on Object catch (error) {
      debugPrint('[ActivityHistoryCuts] persist skipped: $error');
    }
  }
}
