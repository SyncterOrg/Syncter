import 'dart:collection';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/theme/appearance_settings.dart';
import '../../auth/data/sync_client_service.dart';
import '../../settings/data/backup_defaults_service.dart';
import '../../settings/data/sync_preferences_service.dart';
import 'mirrored_repository_sync_service.dart';

final syncedSettingsSyncServiceProvider = Provider<SyncedSettingsSyncService>(
  (ref) => SyncedSettingsSyncService(
    database: ref.watch(appDatabaseProvider),
    syncClientService: ref.watch(syncClientServiceProvider),
    syncPreferencesService: ref.watch(syncPreferencesServiceProvider),
    appearanceSettingsService: ref.watch(appearanceSettingsServiceProvider),
    backupDefaultsService: ref.watch(backupDefaultsServiceProvider),
  ),
);

final syncedSettingsConflictsProvider =
    FutureProvider<List<SyncedSettingsConflict>>(
      (ref) => ref.watch(syncedSettingsSyncServiceProvider).getConflicts(),
    );

final syncedSettingsConflictCountProvider = FutureProvider<int>((ref) async {
  final conflicts = await ref
      .watch(syncedSettingsSyncServiceProvider)
      .getConflicts();
  return conflicts.length;
});

final totalSyncConflictCountProvider = FutureProvider<int>((ref) async {
  final repositoryCount = await ref.watch(
    mirroredRepositoryConflictCountProvider.future,
  );
  final settingsCount = await ref.watch(
    syncedSettingsConflictCountProvider.future,
  );
  return repositoryCount + settingsCount;
});

@immutable
class SyncedSettingsConflict {
  final String id;
  final String kind;
  final String title;
  final Map<String, dynamic> localPayload;
  final Map<String, dynamic> serverPayload;
  final int serverVersion;
  final int updatedAt;
  final String? lastWriterDeviceId;

  const SyncedSettingsConflict({
    required this.id,
    required this.kind,
    required this.title,
    required this.localPayload,
    required this.serverPayload,
    required this.serverVersion,
    required this.updatedAt,
    this.lastWriterDeviceId,
  });

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'kind': kind,
      'title': title,
      'localPayload': localPayload,
      'serverPayload': serverPayload,
      'serverVersion': serverVersion,
      'updatedAt': updatedAt,
      'lastWriterDeviceId': lastWriterDeviceId,
    };
  }

  factory SyncedSettingsConflict.fromJson(Map<String, dynamic> json) {
    return SyncedSettingsConflict(
      id: (json['id'] as String?)?.trim() ?? '',
      kind: (json['kind'] as String?)?.trim() ?? '',
      title: (json['title'] as String?)?.trim() ?? '',
      localPayload: Map<String, dynamic>.from(
        (json['localPayload'] as Map?) ?? const <String, dynamic>{},
      ),
      serverPayload: Map<String, dynamic>.from(
        (json['serverPayload'] as Map?) ?? const <String, dynamic>{},
      ),
      serverVersion: (json['serverVersion'] as num?)?.toInt() ?? 0,
      updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
      lastWriterDeviceId: (json['lastWriterDeviceId'] as String?)?.trim(),
    );
  }
}

@immutable
class SyncedSettingsSyncResult {
  final int pulledCount;
  final int pushedCount;
  final int conflictCount;
  final bool skipped;

  const SyncedSettingsSyncResult({
    required this.pulledCount,
    required this.pushedCount,
    required this.conflictCount,
    this.skipped = false,
  });

  const SyncedSettingsSyncResult.skipped()
    : pulledCount = 0,
      pushedCount = 0,
      conflictCount = 0,
      skipped = true;
}

class _SyncedDocumentState {
  final int? baseVersion;
  final String? lastSyncedPayload;

  const _SyncedDocumentState({this.baseVersion, this.lastSyncedPayload});

  Map<String, dynamic> toJson() {
    return {'baseVersion': baseVersion, 'lastSyncedPayload': lastSyncedPayload};
  }

  factory _SyncedDocumentState.fromJson(Map<String, dynamic> json) {
    return _SyncedDocumentState(
      baseVersion: (json['baseVersion'] as num?)?.toInt(),
      lastSyncedPayload: (json['lastSyncedPayload'] as String?)?.trim(),
    );
  }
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
  static const _conflictsKey = 'synced_settings_sync_conflicts';
  static const _stateKeyPrefix = 'synced_document_state::';

  final AppDatabase _database;
  final SyncClientService _syncClientService;
  final SyncPreferencesService _syncPreferencesService;
  final AppearanceSettingsService _appearanceSettingsService;
  final BackupDefaultsService _backupDefaultsService;

  SyncedSettingsSyncService({
    required AppDatabase database,
    required SyncClientService syncClientService,
    required SyncPreferencesService syncPreferencesService,
    required AppearanceSettingsService appearanceSettingsService,
    required BackupDefaultsService backupDefaultsService,
  }) : _database = database,
       _syncClientService = syncClientService,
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

  Future<SyncedSettingsSyncResult> syncDocuments({
    bool? requireConflictReview,
  }) async {
    final session = await _syncClientService.tryRestoreSession();
    if (session == null && !_syncClientService.isLoggedIn) {
      return const SyncedSettingsSyncResult.skipped();
    }

    final preferences = await _syncPreferencesService.getSettings();
    final shouldRequireReview =
        requireConflictReview ?? preferences.requireConflictReview;

    final nextConflicts = <SyncedSettingsConflict>[];
    var pulledCount = 0;
    var pushedCount = 0;

    for (final descriptor in _descriptors) {
      final localPayload = await descriptor.readLocal();
      final localState = await _readDocumentState(descriptor.kind);
      final remoteDocument = await _syncClientService.getSyncDocument(
        descriptor.kind,
      );

      if (!remoteDocument.exists || remoteDocument.payload == null) {
        try {
          final pushed = await _syncClientService.putSyncDocument(
            kind: descriptor.kind,
            payload: localPayload,
            baseVersion: localState.baseVersion,
          );
          await _writeDocumentState(
            descriptor.kind,
            _SyncedDocumentState(
              baseVersion: pushed.version,
              lastSyncedPayload: _canonicalPayload(localPayload),
            ),
          );
          pushedCount += 1;
        } on SyncDocumentConflictException catch (error) {
          final remotePayload =
              error.remoteDocument.payload ?? const <String, dynamic>{};
          if (!shouldRequireReview) {
            await descriptor.writeLocal(remotePayload);
            await _writeDocumentState(
              descriptor.kind,
              _SyncedDocumentState(
                baseVersion: error.remoteDocument.version,
                lastSyncedPayload: _canonicalPayload(remotePayload),
              ),
            );
            pulledCount += 1;
            continue;
          }

          nextConflicts.add(
            _buildConflict(
              descriptor: descriptor,
              localPayload: localPayload,
              remoteDocument: error.remoteDocument,
            ),
          );
        }
        continue;
      }

      final remotePayload = remoteDocument.payload!;
      final localEqualsRemote = _payloadsEqual(localPayload, remotePayload);
      final localEqualsDefaults = _payloadsEqual(
        localPayload,
        descriptor.defaults,
      );
      final remoteEqualsDefaults = _payloadsEqual(
        remotePayload,
        descriptor.defaults,
      );

      if (localState.baseVersion == null) {
        if (localEqualsRemote) {
          await _writeDocumentState(
            descriptor.kind,
            _SyncedDocumentState(
              baseVersion: remoteDocument.version,
              lastSyncedPayload: _canonicalPayload(remotePayload),
            ),
          );
          continue;
        }

        if (localEqualsDefaults && !remoteEqualsDefaults) {
          await descriptor.writeLocal(remotePayload);
          await _writeDocumentState(
            descriptor.kind,
            _SyncedDocumentState(
              baseVersion: remoteDocument.version,
              lastSyncedPayload: _canonicalPayload(remotePayload),
            ),
          );
          pulledCount += 1;
          continue;
        }

        if (remoteEqualsDefaults && !localEqualsDefaults) {
          try {
            final pushed = await _syncClientService.putSyncDocument(
              kind: descriptor.kind,
              payload: localPayload,
              baseVersion: remoteDocument.version,
            );
            await _writeDocumentState(
              descriptor.kind,
              _SyncedDocumentState(
                baseVersion: pushed.version,
                lastSyncedPayload: _canonicalPayload(localPayload),
              ),
            );
            pushedCount += 1;
            continue;
          } on SyncDocumentConflictException catch (error) {
            if (!shouldRequireReview) {
              final latestPayload =
                  error.remoteDocument.payload ?? const <String, dynamic>{};
              await descriptor.writeLocal(latestPayload);
              await _writeDocumentState(
                descriptor.kind,
                _SyncedDocumentState(
                  baseVersion: error.remoteDocument.version,
                  lastSyncedPayload: _canonicalPayload(latestPayload),
                ),
              );
              pulledCount += 1;
              continue;
            }

            nextConflicts.add(
              _buildConflict(
                descriptor: descriptor,
                localPayload: localPayload,
                remoteDocument: error.remoteDocument,
              ),
            );
            continue;
          }
        }

        if (!shouldRequireReview) {
          await descriptor.writeLocal(remotePayload);
          await _writeDocumentState(
            descriptor.kind,
            _SyncedDocumentState(
              baseVersion: remoteDocument.version,
              lastSyncedPayload: _canonicalPayload(remotePayload),
            ),
          );
          pulledCount += 1;
          continue;
        }

        nextConflicts.add(
          _buildConflict(
            descriptor: descriptor,
            localPayload: localPayload,
            remoteDocument: remoteDocument,
          ),
        );
        continue;
      }

      if (localState.baseVersion == remoteDocument.version) {
        if (!localEqualsRemote) {
          try {
            final pushed = await _syncClientService.putSyncDocument(
              kind: descriptor.kind,
              payload: localPayload,
              baseVersion: remoteDocument.version,
            );
            await _writeDocumentState(
              descriptor.kind,
              _SyncedDocumentState(
                baseVersion: pushed.version,
                lastSyncedPayload: _canonicalPayload(localPayload),
              ),
            );
            pushedCount += 1;
          } on SyncDocumentConflictException catch (error) {
            if (!shouldRequireReview) {
              final latestPayload =
                  error.remoteDocument.payload ?? const <String, dynamic>{};
              await descriptor.writeLocal(latestPayload);
              await _writeDocumentState(
                descriptor.kind,
                _SyncedDocumentState(
                  baseVersion: error.remoteDocument.version,
                  lastSyncedPayload: _canonicalPayload(latestPayload),
                ),
              );
              pulledCount += 1;
              continue;
            }

            nextConflicts.add(
              _buildConflict(
                descriptor: descriptor,
                localPayload: localPayload,
                remoteDocument: error.remoteDocument,
              ),
            );
          }
        } else {
          await _writeDocumentState(
            descriptor.kind,
            _SyncedDocumentState(
              baseVersion: remoteDocument.version,
              lastSyncedPayload: _canonicalPayload(remotePayload),
            ),
          );
        }
        continue;
      }

      if (localEqualsRemote) {
        await _writeDocumentState(
          descriptor.kind,
          _SyncedDocumentState(
            baseVersion: remoteDocument.version,
            lastSyncedPayload: _canonicalPayload(remotePayload),
          ),
        );
        continue;
      }

      final localEqualsLastSynced =
          localState.lastSyncedPayload != null &&
          localState.lastSyncedPayload == _canonicalPayload(localPayload);
      if (localEqualsLastSynced) {
        await descriptor.writeLocal(remotePayload);
        await _writeDocumentState(
          descriptor.kind,
          _SyncedDocumentState(
            baseVersion: remoteDocument.version,
            lastSyncedPayload: _canonicalPayload(remotePayload),
          ),
        );
        pulledCount += 1;
        continue;
      }

      if (!shouldRequireReview) {
        await descriptor.writeLocal(remotePayload);
        await _writeDocumentState(
          descriptor.kind,
          _SyncedDocumentState(
            baseVersion: remoteDocument.version,
            lastSyncedPayload: _canonicalPayload(remotePayload),
          ),
        );
        pulledCount += 1;
        continue;
      }

      nextConflicts.add(
        _buildConflict(
          descriptor: descriptor,
          localPayload: localPayload,
          remoteDocument: remoteDocument,
        ),
      );
    }

    await _writeConflicts(nextConflicts);
    return SyncedSettingsSyncResult(
      pulledCount: pulledCount,
      pushedCount: pushedCount,
      conflictCount: nextConflicts.length,
    );
  }

  Future<List<SyncedSettingsConflict>> getConflicts() async {
    final raw = await _readPreference(_conflictsKey);
    if (raw == null || raw.trim().isEmpty) {
      return const [];
    }

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        return const [];
      }
      return decoded
          .whereType<Map>()
          .map(
            (entry) => SyncedSettingsConflict.fromJson(
              Map<String, dynamic>.from(entry),
            ),
          )
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> applySyncedVersion(String conflictId) async {
    final selected = await _findConflict(conflictId);
    if (selected == null) {
      return;
    }

    final descriptor = _descriptorForKind(selected.kind);
    await descriptor.writeLocal(selected.serverPayload);
    await _writeDocumentState(
      selected.kind,
      _SyncedDocumentState(
        baseVersion: selected.serverVersion,
        lastSyncedPayload: _canonicalPayload(selected.serverPayload),
      ),
    );
    await _removeConflict(conflictId);
  }

  Future<void> keepLocalVersion(String conflictId) async {
    final selected = await _findConflict(conflictId);
    if (selected == null) {
      return;
    }

    final descriptor = _descriptorForKind(selected.kind);
    final localPayload = await descriptor.readLocal();
    final pushed = await _syncClientService.putSyncDocument(
      kind: selected.kind,
      payload: localPayload,
      baseVersion: selected.serverVersion,
    );
    await _writeDocumentState(
      selected.kind,
      _SyncedDocumentState(
        baseVersion: pushed.version,
        lastSyncedPayload: _canonicalPayload(localPayload),
      ),
    );
    await _removeConflict(conflictId);
  }

  Future<void> dismissConflict(String conflictId) {
    return _removeConflict(conflictId);
  }

  SyncedSettingsConflict _buildConflict({
    required _SyncedDocumentDescriptor descriptor,
    required Map<String, dynamic> localPayload,
    required SyncDocumentSnapshot remoteDocument,
  }) {
    return SyncedSettingsConflict(
      id: '${descriptor.kind}_${remoteDocument.version}',
      kind: descriptor.kind,
      title: descriptor.title,
      localPayload: Map<String, dynamic>.from(localPayload),
      serverPayload: Map<String, dynamic>.from(
        remoteDocument.payload ?? const <String, dynamic>{},
      ),
      serverVersion: remoteDocument.version,
      updatedAt: remoteDocument.updatedAt ?? 0,
      lastWriterDeviceId: remoteDocument.lastWriterDeviceId,
    );
  }

  _SyncedDocumentDescriptor _descriptorForKind(String kind) {
    for (final descriptor in _descriptors) {
      if (descriptor.kind == kind) {
        return descriptor;
      }
    }

    throw StateError('Unsupported synced document kind: $kind');
  }

  Future<SyncedSettingsConflict?> _findConflict(String conflictId) async {
    final conflicts = await getConflicts();
    for (final conflict in conflicts) {
      if (conflict.id == conflictId) {
        return conflict;
      }
    }
    return null;
  }

  Future<_SyncedDocumentState> _readDocumentState(String kind) async {
    final raw = await _readPreference('$_stateKeyPrefix$kind');
    if (raw == null || raw.trim().isEmpty) {
      return const _SyncedDocumentState();
    }

    try {
      return _SyncedDocumentState.fromJson(
        Map<String, dynamic>.from(jsonDecode(raw) as Map),
      );
    } catch (_) {
      return const _SyncedDocumentState();
    }
  }

  Future<void> _writeDocumentState(String kind, _SyncedDocumentState state) {
    return _database
        .into(_database.appPreferences)
        .insertOnConflictUpdate(
          AppPreferencesCompanion.insert(
            key: '$_stateKeyPrefix$kind',
            value: jsonEncode(state.toJson()),
          ),
        );
  }

  Future<void> _removeConflict(String conflictId) async {
    final conflicts = await getConflicts();
    await _writeConflicts(
      conflicts.where((conflict) => conflict.id != conflictId).toList(),
    );
  }

  Future<void> _writeConflicts(List<SyncedSettingsConflict> conflicts) {
    return _database
        .into(_database.appPreferences)
        .insertOnConflictUpdate(
          AppPreferencesCompanion.insert(
            key: _conflictsKey,
            value: jsonEncode(
              conflicts.map((entry) => entry.toJson()).toList(),
            ),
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
