import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/ffi/bridge_platform.dart';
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
      browseCacheMemoryCapMB: json['browseCacheMemoryCapMB'] as int? ?? 512,
    );
  }

  Map<String, dynamic> toJson() => {
    'compression': normalizeBackupCompression(compression),
    'browseCacheMemoryCapMB': browseCacheMemoryCapMB,
  };
}

final backupDefaultsServiceProvider = Provider<BackupDefaultsService>((ref) {
  return BackupDefaultsService(ref.watch(appDatabaseProvider));
});

final globalBackupDefaultsProvider = FutureProvider<GlobalBackupDefaults>((
  ref,
) {
  return ref.watch(backupDefaultsServiceProvider).getGlobalDefaults();
});

class BackupDefaultsService {
  final AppDatabase _database;
  static const _globalDefaultsKey = 'global_backup_defaults';

  BackupDefaultsService(this._database);

  Future<GlobalBackupDefaults> getGlobalDefaults() async {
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
  }
}
