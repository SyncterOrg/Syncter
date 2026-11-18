import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart' hide SyncJob;
import '../../../core/ffi/bridge_platform.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../domain/sync_types.dart';
import '../data/sync_policy_service.dart';

final maintenanceRunnerProvider = Provider<MaintenanceRunner>((ref) {
  return MaintenanceRunner(
    database: ref.watch(appDatabaseProvider),
    syncPolicyService: ref.watch(syncPolicyServiceProvider),
    repositoryConfigService: ref.watch(repositoryConfigServiceProvider),
  );
});

class MaintenanceRunner {
  final AppDatabase _database;
  final SyncPolicyService _syncPolicyService;
  final RepositoryConfigService _repositoryConfigService;

  MaintenanceRunner({
    required AppDatabase database,
    required SyncPolicyService syncPolicyService,
    required RepositoryConfigService repositoryConfigService,
  }) : _database = database,
       _syncPolicyService = syncPolicyService,
       _repositoryConfigService = repositoryConfigService;

  Future<MaintenanceResult> runRetention({
    required String repositoryId,
    required String password,
    RetentionPolicy? policy,
  }) async {
    final retention =
        policy ?? (await _syncPolicyService.getPolicy(repositoryId)).retention;

    final forget = MaintenanceResult.fromMap(
      await FFIBridge.forgetByPolicy(
        password: password,
        policy: retention.toJson(),
      ),
    );
    if (!forget.success) {
      return forget;
    }
    if (!retention.autoPrune) {
      return forget;
    }

    // There is no UI field for the prune threshold yet; runPrune defaults to 5%.
    final prune = await runPrune(password: password);
    if (!prune.success) {
      return MaintenanceResult(
        success: false,
        message: forget.message,
        error:
            'Retention forget succeeded but prune failed: '
            '${prune.error ?? 'unknown error'}',
        removedSnapshots: forget.removedSnapshots,
      );
    }
    return MaintenanceResult(
      success: true,
      message: 'Retention forget and prune completed successfully',
      removedSnapshots: forget.removedSnapshots,
      pruned: true,
    );
  }

  Future<MaintenanceResult> runCheck({required String password}) async {
    final result = await FFIBridge.check(password);
    return MaintenanceResult.fromMap(result);
  }

  Future<MaintenanceResult> runPrune({
    required String password,
    String unusedPercent = '5',
  }) async {
    final result = await FFIBridge.prune(password, unusedPercent);
    return MaintenanceResult.fromMap(result);
  }

  Future<void> evaluateMaintenance() async {
    try {
      final repos = await _syncPolicyService.getRepositoriesWithScheduledSync();

      for (final entry in repos) {
        final policy = entry.$2;
        if (policy.mode != SyncMode.backup) continue;
        if (!policy.retention.autoPrune && !policy.retention.autoCheck) {
          continue;
        }

        final repo = await _getRepository(entry.$1);
        if (repo == null) continue;

        final lastCheckRaw = await _readPreference(
          'maintenance_last_check::${entry.$1}',
        );
        final lastCheck = lastCheckRaw != null
            ? DateTime.fromMillisecondsSinceEpoch(int.parse(lastCheckRaw))
            : null;

        final hoursSinceCheck = lastCheck != null
            ? DateTime.now().difference(lastCheck).inHours
            : policy.retention.checkIntervalHours + 1;

        if (hoursSinceCheck >= policy.retention.checkIntervalHours) {
          if (policy.retention.autoCheck) {
            await runCheck(password: repo.password);
          }
          if (policy.retention.autoPrune) {
            await runRetention(repositoryId: entry.$1, password: repo.password);
          }
          await _writePreference(
            'maintenance_last_check::${entry.$1}',
            DateTime.now().millisecondsSinceEpoch.toString(),
          );
        }
      }
    } catch (e, st) {
      debugPrint('[MaintenanceRunner] evaluateMaintenance error: $e\n$st');
    }
  }

  Future<_SimpleRepo?> _getRepository(String repositoryId) async {
    try {
      final repos = await _repositoryConfigService.getRepositories();
      final match = repos.where((r) => r.id == repositoryId).firstOrNull;
      if (match == null) return null;
      return _SimpleRepo(id: match.id, password: match.password);
    } catch (_) {
      return null;
    }
  }

  Future<String?> _readPreference(String key) async {
    final row = await (_database.select(
      _database.appPreferences,
    )..where((t) => t.key.equals(key))).getSingleOrNull();
    return row?.value;
  }

  Future<void> _writePreference(String key, String value) {
    return _database
        .into(_database.appPreferences)
        .insertOnConflictUpdate(
          AppPreferencesCompanion.insert(key: key, value: value),
        );
  }
}

class _SimpleRepo {
  final String id;
  final String password;
  const _SimpleRepo({required this.id, required this.password});
}

class MaintenanceResult {
  final bool success;
  final String? message;
  final String? error;
  final int? removedSnapshots;
  final bool pruned;

  const MaintenanceResult({
    required this.success,
    this.message,
    this.error,
    this.removedSnapshots,
    this.pruned = false,
  });

  factory MaintenanceResult.fromMap(Map<String, dynamic> map) {
    final data = map['data'] as Map<String, dynamic>?;
    return MaintenanceResult(
      success: map['success'] == true,
      message: data?['message'] as String?,
      error: map['error'] as String?,
      removedSnapshots:
          (data?['removed_snapshots'] as num?)?.toInt() ??
          (data?['removed'] as List?)?.length,
    );
  }
}
