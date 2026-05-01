import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../../core/database/app_database.dart';
import '../../../core/ffi/bridge_platform.dart';
import '../../../core/platform/app_runtime.dart';
import '../../auth/data/sync_client_service.dart';
import '../../dashboard/domain/repository_config.dart';

const kBackupCompressionAuto = 'auto';
const kBackupCompressionOff = 'off';
const kBackupCompressionFastest = 'fastest';
const kBackupCompressionBetter = 'better';
const kBackupCompressionMax = 'max';

const backupCompressionModes = <String>[
  kBackupCompressionAuto,
  kBackupCompressionOff,
  kBackupCompressionFastest,
  kBackupCompressionBetter,
  kBackupCompressionMax,
];

String normalizeBackupCompression(String? value) {
  final normalized = value?.trim().toLowerCase() ?? '';
  if (backupCompressionModes.contains(normalized)) {
    return normalized;
  }
  return kBackupCompressionAuto;
}

String backupCompressionLabel(String value) {
  switch (normalizeBackupCompression(value)) {
    case kBackupCompressionOff:
      return 'Off';
    case kBackupCompressionFastest:
      return 'Fastest';
    case kBackupCompressionBetter:
      return 'Better';
    case kBackupCompressionMax:
      return 'Max';
    case kBackupCompressionAuto:
      return 'Auto';
  }

  return 'Auto';
}

class GlobalBackupDefaults {
  final String compression;
  final int browseCacheMemoryCapMB;

  const GlobalBackupDefaults({
    this.compression = kBackupCompressionAuto,
    this.browseCacheMemoryCapMB = 512,
  });

  factory GlobalBackupDefaults.fromJson(Map<String, dynamic> json) {
    return GlobalBackupDefaults(
      compression: normalizeBackupCompression(json['compression'] as String?),
      browseCacheMemoryCapMB:
          json['browseCacheMemoryCapMB'] as int? ??
          json['fastListMemoryCapMB'] as int? ??
          512,
    );
  }

  Map<String, dynamic> toJson() => {
    'compression': normalizeBackupCompression(compression),
    'browseCacheMemoryCapMB': browseCacheMemoryCapMB,
  };
}

final backupDefaultsServiceProvider = Provider<BackupDefaultsService>((ref) {
  return BackupDefaultsService(
    ref.watch(appDatabaseProvider),
    const FlutterSecureStorage(),
    ref.watch(syncClientServiceProvider),
  );
});

final globalBackupDefaultsProvider = FutureProvider<GlobalBackupDefaults>((
  ref,
) {
  return ref.watch(backupDefaultsServiceProvider).getGlobalDefaults();
});

class BackupDefaultsService {
  final AppDatabase _database;
  final FlutterSecureStorage _storage;
  final SyncClientService _syncClientService;
  static const _globalDefaultsKey = 'global_backup_defaults';
  Future<void>? _migrationFuture;

  BackupDefaultsService(this._database, this._storage, this._syncClientService);

  Future<GlobalBackupDefaults> getGlobalDefaults() async {
    await _ensureMigrated();
    final raw = await _readPreference(_globalDefaultsKey);
    if (raw == null || raw.trim().isEmpty) {
      return const GlobalBackupDefaults();
    }

    try {
      final defaults = GlobalBackupDefaults.fromJson(
        Map<String, dynamic>.from(jsonDecode(raw) as Map),
      );
      try {
        await _syncOptimizationSettings(defaults);
      } catch (e) {
        // ignore: avoid_print
        print('[Settings] Failed to sync optimization settings on read: $e');
      }
      return defaults;
    } catch (_) {
      return const GlobalBackupDefaults();
    }
  }

  Future<void> updateGlobalDefaults(GlobalBackupDefaults defaults) {
    return _updateDefaults(defaults);
  }

  Future<String> getGlobalCompression() async {
    return (await getGlobalDefaults()).compression;
  }

  Future<void> setGlobalCompression(String value) async {
    final current = await getGlobalDefaults();
    await _updateDefaults(
      GlobalBackupDefaults(
        compression: normalizeBackupCompression(value),
        browseCacheMemoryCapMB: current.browseCacheMemoryCapMB,
      ),
    );
  }

  Future<void> setBrowseCacheMemoryCap(int capMB) async {
    final current = await getGlobalDefaults();
    await _updateDefaults(
      GlobalBackupDefaults(
        compression: current.compression,
        browseCacheMemoryCapMB: capMB,
      ),
    );
  }

  Future<void> _updateDefaults(GlobalBackupDefaults defaults) async {
    await _ensureMigrated();
    await _database
        .into(_database.appPreferences)
        .insertOnConflictUpdate(
          AppPreferencesCompanion.insert(
            key: _globalDefaultsKey,
            value: jsonEncode(defaults.toJson()),
          ),
        );

    // Sync to Go FFI
    try {
      await _syncOptimizationSettings(defaults);
    } catch (e) {
      // ignore: avoid_print
      print('[Settings] Failed to sync optimization settings to Go: $e');
    }
  }

  Future<String> resolveCompressionForRepository(
    RepositoryConfig? repository,
  ) async {
    final repoCompression = repository?.defaultCompression.trim() ?? '';
    if (repoCompression.isNotEmpty) {
      return normalizeBackupCompression(repoCompression);
    }
    return getGlobalCompression();
  }

  Future<void> _ensureMigrated() {
    return _migrationFuture ??= _migrateLegacyStorage();
  }

  Future<void> _migrateLegacyStorage() async {
    final existing = await _readPreference(_globalDefaultsKey);
    if (existing != null && existing.trim().isNotEmpty) {
      return;
    }

    final raw = await _storage.read(key: _globalDefaultsKey);
    if (raw == null || raw.trim().isEmpty) {
      return;
    }

    await _database
        .into(_database.appPreferences)
        .insertOnConflictUpdate(
          AppPreferencesCompanion.insert(key: _globalDefaultsKey, value: raw),
        );
    await _storage.delete(key: _globalDefaultsKey);
  }

  Future<String?> _readPreference(String key) async {
    final row = await (_database.select(
      _database.appPreferences,
    )..where((table) => table.key.equals(key))).getSingleOrNull();
    return row?.value;
  }

  Future<void> _syncOptimizationSettings(GlobalBackupDefaults defaults) async {
    await FFIBridge.updateOptimizationSettings(
      browseCacheMemoryCapMB: defaults.browseCacheMemoryCapMB,
    );

    if (AppRuntime.isEmbeddedWeb) {
      await _syncClientService.updateEmbeddedLocalOptimizationSettings(
        browseCacheMemoryCapMB: defaults.browseCacheMemoryCapMB,
      );
    }
  }
}
