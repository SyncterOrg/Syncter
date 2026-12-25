import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/theme/appearance_settings.dart';
import '../../account/data/engine_account.dart';
import '../../settings/data/backup_defaults_service.dart';
import '../../settings/data/sync_preferences_service.dart';

final syncedSettingsSyncServiceProvider = Provider<SyncedSettingsSyncService>(
  (ref) => SyncedSettingsSyncService(
    database: ref.watch(appDatabaseProvider),
    account: ref.watch(engineAccountProvider),
    syncPreferencesService: ref.watch(syncPreferencesServiceProvider),
    appearanceSettingsService: ref.watch(appearanceSettingsServiceProvider),
    backupDefaultsService: ref.watch(backupDefaultsServiceProvider),
  ),
);

@immutable
class SyncedSettingsSyncResult {
  final int pulledCount;
  final int pushedCount;
  final bool skipped;

  const SyncedSettingsSyncResult({
    required this.pulledCount,
    required this.pushedCount,
    this.skipped = false,
  });

  const SyncedSettingsSyncResult.skipped()
    : pulledCount = 0,
      pushedCount = 0,
      skipped = true;
}

class _SyncedDocumentDescriptor {
  final String kind;
  final String title;
  final Future<Map<String, dynamic>> Function() readLocal;
  final Future<void> Function(Map<String, dynamic> payload) writeLocal;
  final Map<String, dynamic> defaults;

  const _SyncedDocumentDescriptor({
    required this.kind,
    required this.title,
    required this.readLocal,
    required this.writeLocal,
    required this.defaults,
  });
}

class SyncedSettingsSyncService {
  static const _stateKeyPrefix = 'synced_document_state::';

  final AppDatabase _database;
  final EngineAccount _account;
  final SyncPreferencesService _syncPreferencesService;
  final AppearanceSettingsService _appearanceSettingsService;
  final BackupDefaultsService _backupDefaultsService;

  SyncedSettingsSyncService({
    required AppDatabase database,
    required EngineAccount account,
    required SyncPreferencesService syncPreferencesService,
    required AppearanceSettingsService appearanceSettingsService,
    required BackupDefaultsService backupDefaultsService,
  }) : _database = database,
       _account = account,
       _syncPreferencesService = syncPreferencesService,
       _appearanceSettingsService = appearanceSettingsService,
       _backupDefaultsService = backupDefaultsService;

  Iterable<_SyncedDocumentDescriptor> get _descriptors => [
    _SyncedDocumentDescriptor(
      kind: 'sync_preferences',
      title: 'Sync Preferences',
      readLocal: () async =>
          (await _syncPreferencesService.getSettings()).toJson(),
      writeLocal: (payload) async {
        await _syncPreferencesService.updateSettings(
          SyncPreferences.fromJson(payload),
        );
      },
      defaults: SyncPreferences.defaults.toJson(),
    ),
    _SyncedDocumentDescriptor(
      kind: 'appearance_settings',
      title: 'Appearance Settings',
      readLocal: () async =>
          (await _appearanceSettingsService.getSettings()).toJson(),
      writeLocal: (payload) async {
        await _appearanceSettingsService.updateSettings(
          AppearanceSettings.fromJson(payload),
        );
      },
      defaults: AppearanceSettings.defaults.toJson(),
    ),
    _SyncedDocumentDescriptor(
      kind: 'global_backup_defaults',
      title: 'Backup Defaults',
      readLocal: () async =>
          (await _backupDefaultsService.getGlobalDefaults()).toJson(),
      writeLocal: (payload) async {
        await _backupDefaultsService.updateGlobalDefaults(
          GlobalBackupDefaults.fromJson(payload),
        );
      },
      defaults: const GlobalBackupDefaults().toJson(),
    ),
  ];

  /// Moves each synced setting between this device and the account bundle.
  Future<SyncedSettingsSyncResult> syncDocuments() async {
    final status = await _account.status();
    if (!status.signedIn) {
      return const SyncedSettingsSyncResult.skipped();
    }

    var pulledCount = 0;
    var pushedCount = 0;

    for (final descriptor in _descriptors) {
      final localPayload = await descriptor.readLocal();
      final localKey = _canonicalPayload(localPayload);
      final lastSynced = await _readLastSynced(descriptor.kind);
      final remotePayload = await _account.documentGet(descriptor.kind);

      if (remotePayload == null) {
        await _account.documentSet(descriptor.kind, localPayload);
        await _writeLastSynced(descriptor.kind, localKey);
        pushedCount += 1;
        continue;
      }

      // Settings of a newer version of the app stay in the document.
      final merged = {...remotePayload, ...localPayload};
      if (_payloadsEqual(merged, remotePayload)) {
        await _writeLastSynced(descriptor.kind, localKey);
        continue;
      }

      // After a sync, a local change is newer than the account's copy. On the
      // first sync from this device, a custom local value is kept only when the
      // account still holds the defaults.
      final pushLocal = lastSynced == null
          ? _payloadsEqual(remotePayload, descriptor.defaults) &&
                !_payloadsEqual(localPayload, descriptor.defaults)
          : lastSynced != localKey;

      if (pushLocal) {
        await _account.documentSet(descriptor.kind, merged);
        await _writeLastSynced(descriptor.kind, localKey);
        pushedCount += 1;
      } else {
        await descriptor.writeLocal(remotePayload);
        // As this version keeps it: compared with the document itself, a
        // setting that this version does not know would look like a change here.
        await _writeLastSynced(
          descriptor.kind,
          _canonicalPayload(await descriptor.readLocal()),
        );
        pulledCount += 1;
      }
    }

    return SyncedSettingsSyncResult(
      pulledCount: pulledCount,
      pushedCount: pushedCount,
    );
  }

  /// Canonical JSON of the payload this device last synced, or null before its
  /// first sync.
  Future<String?> _readLastSynced(String kind) async {
    final raw = await _readPreference('$_stateKeyPrefix$kind');
    if (raw == null || raw.trim().isEmpty) return null;
    return raw;
  }

  Future<void> _writeLastSynced(String kind, String canonicalPayload) {
    return _database
        .into(_database.appPreferences)
        .insertOnConflictUpdate(
          AppPreferencesCompanion.insert(
            key: '$_stateKeyPrefix$kind',
            value: canonicalPayload,
          ),
        );
  }

  Future<String?> _readPreference(String key) async {
    final row = await (_database.select(
      _database.appPreferences,
    )..where((table) => table.key.equals(key))).getSingleOrNull();
    return row?.value;
  }
}

String _canonicalPayload(Map<String, dynamic> payload) {
  return jsonEncode(_canonicalizeValue(payload));
}

bool _payloadsEqual(Map<String, dynamic> left, Map<String, dynamic> right) {
  return _canonicalPayload(left) == _canonicalPayload(right);
}

Object? _canonicalizeValue(Object? value) {
  if (value is Map) {
    final sorted = SplayTreeMap<String, Object?>();
    for (final entry in value.entries) {
      sorted[entry.key.toString()] = _canonicalizeValue(entry.value);
    }
    return sorted;
  }
  if (value is List) {
    return value.map(_canonicalizeValue).toList(growable: false);
  }
  return value;
}
