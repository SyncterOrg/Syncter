import 'dart:async';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/dashboard/application/repository_browser_controller.dart';
import '../../features/settings/data/backup_defaults_service.dart';
import '../../features/settings/data/sync_preferences_service.dart';
import '../vault/vault_providers.dart';
import '../vault/vault_service.dart';
import 'app_database.dart';

/// Notices writes by another process (the syncter CLI or daemon) and makes
/// the UI re-read. SQLite bumps `PRAGMA data_version` only for commits made
/// by other connections, so the app's own writes never trigger a refresh.
/// The vault file is re-read on the same tick.
class ExternalChangeMonitor {
  ExternalChangeMonitor({
    required AppDatabase database,
    required void Function() onDatabaseChanged,
    VaultService? vault,
    void Function()? onVaultChanged,
    this.interval = const Duration(seconds: 2),
  }) : _database = database,
       _onDatabaseChanged = onDatabaseChanged,
       _vault = vault,
       _onVaultChanged = onVaultChanged;

  final AppDatabase _database;
  final void Function() _onDatabaseChanged;
  final VaultService? _vault;
  final void Function()? _onVaultChanged;
  final Duration interval;

  Timer? _timer;
  bool _checking = false;
  int? _lastVersion;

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
      final vault = _vault;
      if (vault != null && await vault.reloadFromDisk()) {
        _onVaultChanged?.call();
      }
      final row = await _database
          .customSelect('PRAGMA data_version')
          .getSingle();
      final version = row.data.values.first as int;
      if (_lastVersion == null) {
        _lastVersion = version;
        return false;
      }
      if (version == _lastVersion) return false;
      _lastVersion = version;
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
    vault: ref.watch(vaultServiceProvider),
    onVaultChanged: () {
      // A new or replaced vault changes the lock state; keys feed repositories.
      ref.read(vaultGateControllerProvider.notifier).refresh();
      ref.invalidate(repositoriesProvider);
    },
  );
  ref.onDispose(monitor.stop);
  return monitor;
});
