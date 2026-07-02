import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart' hide SyncJob;
import '../domain/sync_types.dart';

final syncPolicyServiceProvider = Provider<SyncPolicyService>((ref) {
  return SyncPolicyService(database: ref.watch(appDatabaseProvider));
});

class SyncPolicyService {
  static const _policyKeyPrefix = 'sync_policy::';

  final AppDatabase _database;

  SyncPolicyService({required AppDatabase database}) : _database = database;

  Future<SyncPolicy> getPolicy(String repositoryId) async {
    final raw = await _readPreference('$_policyKeyPrefix$repositoryId');
    if (raw == null || raw.trim().isEmpty) {
      return const SyncPolicy();
    }
    try {
      return SyncPolicy.fromJson(
        Map<String, dynamic>.from(jsonDecode(raw) as Map),
      );
    } catch (_) {
      return const SyncPolicy();
    }
  }

  Future<void> savePolicy(String repositoryId, SyncPolicy policy) {
    return _database
        .into(_database.appPreferences)
        .insertOnConflictUpdate(
          AppPreferencesCompanion.insert(
            key: '$_policyKeyPrefix$repositoryId',
            value: jsonEncode(policy.toJson()),
          ),
        );
  }

  Future<void> deletePolicy(String repositoryId) async {
    final row = await (_database.select(
      _database.appPreferences,
    )..where((t) => t.key.equals('$_policyKeyPrefix$repositoryId')))
        .getSingleOrNull();
    if (row != null) {
      await (_database.delete(
        _database.appPreferences,
      )..where((t) => t.key.equals('$_policyKeyPrefix$repositoryId')))
          .go();
    }
  }

  Future<List<String>> getRepositoryIdsWithTrigger(SyncTrigger trigger) async {
    final rows = await (_database.select(
      _database.appPreferences,
    )).get();

    final ids = <String>[];
    for (final row in rows) {
      if (!row.key.startsWith(_policyKeyPrefix)) continue;
      try {
        final repoId = row.key.substring(_policyKeyPrefix.length);
        final policy = SyncPolicy.fromJson(
          Map<String, dynamic>.from(jsonDecode(row.value) as Map),
        );
        if (policy.trigger == trigger) {
          ids.add(repoId);
        }
      } catch (_) {
        continue;
      }
    }
    return ids;
  }

  Future<List<(String, SyncPolicy)>> getRepositoriesWithScheduledSync() async {
    final rows = await (_database.select(
      _database.appPreferences,
    )).get();

    final results = <(String, SyncPolicy)>[];
    for (final row in rows) {
      if (!row.key.startsWith(_policyKeyPrefix)) continue;
      try {
        final repoId = row.key.substring(_policyKeyPrefix.length);
        final policy = SyncPolicy.fromJson(
          Map<String, dynamic>.from(jsonDecode(row.value) as Map),
        );
        if (policy.trigger == SyncTrigger.scheduled ||
            policy.trigger == SyncTrigger.onFileChange) {
          results.add((repoId, policy));
        }
      } catch (_) {
        continue;
      }
    }
    return results;
  }

  bool shouldSkipForBattery(SyncPolicy policy) {
    if (!policy.batteryAware) return false;
    return false;
  }

  bool shouldSkipForNetwork(SyncPolicy policy) {
    if (policy.network == NetworkConstraint.any) return false;
    return false;
  }

  Future<String?> _readPreference(String key) async {
    final row = await (_database.select(
      _database.appPreferences,
    )..where((t) => t.key.equals(key))).getSingleOrNull();
    return row?.value;
  }
}
