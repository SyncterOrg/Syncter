import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart' hide SyncJob;
import '../../../core/ffi/repository.dart';
import '../../../core/ffi/selected_repository_session.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/domain/repository_config.dart';
import '../domain/sync_types.dart';
import '../data/sync_policy_service.dart';

final maintenanceRunnerProvider = Provider<MaintenanceRunner>((ref) {
  return MaintenanceRunner(
    database: ref.watch(appDatabaseProvider),
    syncPolicyService: ref.watch(syncPolicyServiceProvider),
    repositoryConfigService: ref.watch(repositoryConfigServiceProvider),
    sessions: ref.watch(selectedRepositorySessionFacadeProvider),
  );
});

class MaintenanceRunner {
  final AppDatabase _database;
  final SyncPolicyService _syncPolicyService;
  final RepositoryConfigService _repositoryConfigService;
  final SelectedRepositorySessionFacade _sessions;

  MaintenanceRunner({
    required AppDatabase database,
    required SyncPolicyService syncPolicyService,
    required RepositoryConfigService repositoryConfigService,
    required SelectedRepositorySessionFacade sessions,
  }) : _database = database,
       _syncPolicyService = syncPolicyService,
       _repositoryConfigService = repositoryConfigService,
       _sessions = sessions;

  /// Runs [action] on a handle connected to [repositoryId]'s own
  /// repository. Forget and prune delete data: they must never run on
  /// whichever repository another screen connected last.
  Future<MaintenanceResult> _onRepository(
    String repositoryId,
    Future<MaintenanceResult> Function(FFIRepository repo, String password)
    action,
  ) async {
    final config = await _getRepository(repositoryId);
    if (config == null) {
      return const MaintenanceResult(
        success: false,
        error: 'Backup location not found',
      );
    }
    try {
      final session = await _sessions.connectRepository(config);
      return await action(session.ffiRepository, config.password);
    } on FfiException catch (error) {
      return MaintenanceResult(success: false, error: error.message);
    }
  }

  Future<MaintenanceResult> runRetention({
    required String repositoryId,
    RetentionPolicy? policy,
  }) async {
    final retention =
        policy ?? (await _syncPolicyService.getPolicy(repositoryId)).retention;

    final forget = await _onRepository(repositoryId, (repo, password) async {
      final data = await repo.forgetByPolicy(
        password: password,
        policy: retention.toJson(),
      );
      return MaintenanceResult.fromMap({'success': true, 'data': data});
    });
    if (!forget.success) {
      return forget;
    }
    if (!retention.autoPrune) {
      return forget;
    }

    // There is no UI field for the prune threshold yet; runPrune defaults to 5%.
    final prune = await runPrune(repositoryId: repositoryId);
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

  Future<MaintenanceResult> runCheck({required String repositoryId}) {
    return _onRepository(repositoryId, (repo, password) async {
      final data = await repo.check(password);
      return MaintenanceResult.fromMap({'success': true, 'data': data});
    });
  }

  Future<MaintenanceResult> runPrune({
    required String repositoryId,
    String unusedPercent = '5',
  }) {
    return _onRepository(repositoryId, (repo, password) async {
      await repo.prune(password, unusedPercent);
      return const MaintenanceResult(success: true, pruned: true);
    });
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
            await runCheck(repositoryId: entry.$1);
          }
          if (policy.retention.autoPrune) {
            await runRetention(repositoryId: entry.$1);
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

  Future<RepositoryConfig?> _getRepository(String repositoryId) async {
    try {
      final repos = await _repositoryConfigService.getRepositories();
      return repos.where((r) => r.id == repositoryId).firstOrNull;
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
