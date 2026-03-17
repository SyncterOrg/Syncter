import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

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

  const GlobalBackupDefaults({this.compression = kBackupCompressionAuto});

  factory GlobalBackupDefaults.fromJson(Map<String, dynamic> json) {
    return GlobalBackupDefaults(
      compression: normalizeBackupCompression(json['compression'] as String?),
    );
  }

  Map<String, dynamic> toJson() => {
    'compression': normalizeBackupCompression(compression),
  };
}

final backupDefaultsServiceProvider = Provider<BackupDefaultsService>((ref) {
  return BackupDefaultsService(const FlutterSecureStorage());
});

class BackupDefaultsService {
  final FlutterSecureStorage _storage;
  static const _globalDefaultsKey = 'global_backup_defaults';

  BackupDefaultsService(this._storage);

  Future<GlobalBackupDefaults> getGlobalDefaults() async {
    final raw = await _storage.read(key: _globalDefaultsKey);
    if (raw == null || raw.trim().isEmpty) {
      return const GlobalBackupDefaults();
    }

    try {
      return GlobalBackupDefaults.fromJson(
        Map<String, dynamic>.from(jsonDecode(raw) as Map),
      );
    } catch (_) {
      return const GlobalBackupDefaults();
    }
  }

  Future<String> getGlobalCompression() async {
    return (await getGlobalDefaults()).compression;
  }

  Future<void> setGlobalCompression(String value) async {
    final defaults = GlobalBackupDefaults(
      compression: normalizeBackupCompression(value),
    );
    await _storage.write(
      key: _globalDefaultsKey,
      value: jsonEncode(defaults.toJson()),
    );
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
}
