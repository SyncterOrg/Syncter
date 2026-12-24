import 'dart:async';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/dashboard/application/repository_browser_controller.dart';
import '../../features/settings/data/backup_defaults_service.dart';
import '../../features/settings/data/sync_preferences_service.dart';
import '../ffi/scheduler_state_controller.dart';
import 'app_database.dart';

/// Notices writes by another process (the syncter CLI or daemon) and makes
/// the UI re-read. SQLite bumps `PRAGMA data_version` only for commits made
/// by other connections, so the app's own writes never trigger a refresh.
class ExternalChangeMonitor {
  ExternalChangeMonitor({
    required AppDatabase database,
    required void Function() onDatabaseChanged,
    bool Function()? jobRuns,
    DateTime Function() now = DateTime.now,
    this.interval = const Duration(seconds: 2),
  }) : _database = database,
       _onDatabaseChanged = onDatabaseChanged,
       _jobRuns = jobRuns,
       _now = now;

  final AppDatabase _database;
  final void Function() _onDatabaseChanged;
  final Duration interval;

  /// Whether the scheduler of this app runs a job. Its progress is a write by
  /// another connection too, every second.
  final bool Function()? _jobRuns;
  final DateTime Function() _now;

  /// How often the whole app reads again while such a job runs.
  static const _whileJobRuns = Duration(minutes: 1);

  Timer? _timer;
  bool _checking = false;
  int? _lastVersion;
  bool _unread = false;
  DateTime? _lastRefresh;

  void start() {
    if (_timer != null) return;
    _timer = Timer.periodic(interval, (_) => unawaited(check()));
    unawaited(check());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  /// Reads `PRAGMA data_version` and reports whether another process wrote
  /// since the previous read. The first read only records the baseline.
  @visibleForTesting
  Future<bool> check() async {
    // The timer can fire again while a slow read is still in flight.
    if (_checking) return false;
    _checking = true;
    try {
      final row = await _database
          .customSelect('PRAGMA data_version')
          .getSingle();
      final version = row.data.values.first as int;
      if (_lastVersion == null) {
        _lastVersion = version;
        return false;
      }
      final changed = version != _lastVersion;
      _lastVersion = version;
      _unread = _unread || changed;
      if (!_unread) return false;
      final now = _now();
      if (_jobRuns?.call() ?? false) {
        final last = _lastRefresh ??= now;
        if (now.difference(last) < _whileJobRuns) {
          if (changed) {
            _database.notifyUpdates({
              for (final table in <TableInfo<Table, dynamic>>[
                _database.syncJobs,
                _database.syncRuns,
                _database.syncConflicts,
              ])
                TableUpdate.onTable(table),
            });
          }
          return false;
        }
      }
      _unread = false;
      _lastRefresh = now;
      _database.notifyUpdates({
        for (final table in _database.allTables) TableUpdate.onTable(table),
      });
      _onDatabaseChanged();
      return true;
    } catch (error, stackTrace) {
      debugPrint('[ExternalChangeMonitor] check failed: $error\n$stackTrace');
      return false;
    } finally {
      _checking = false;
    }
  }
}

final externalChangeMonitorProvider = Provider<ExternalChangeMonitor>((ref) {
  final monitor = ExternalChangeMonitor(
    database: ref.watch(appDatabaseProvider),
    onDatabaseChanged: () {
      ref.invalidate(repositoriesProvider);
      ref.invalidate(storedSelectedRepositoryIdProvider);
      ref.invalidate(globalBackupDefaultsProvider);
      ref.invalidate(syncPreferencesControllerProvider);
    },
    jobRuns: () => ref.read(schedulerStateControllerProvider).hasActiveJob,
  );
  ref.onDispose(monitor.stop);
  return monitor;
});
