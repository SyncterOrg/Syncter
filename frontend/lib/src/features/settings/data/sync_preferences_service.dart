import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';

const syncIntervalOptions = <int>[5, 15, 30, 60, 180, 360];

String syncIntervalLabel(int minutes) {
  if (minutes < 60) {
    return '$minutes min';
  }
  if (minutes % 60 == 0) {
    final hours = minutes ~/ 60;
    return hours == 1 ? '1 hr' : '$hours hr';
  }
  final hours = minutes / 60;
  return '${hours.toStringAsFixed(1)} hr';
}

@immutable
class SyncPreferences {
  final bool syncOnLaunch;
  final bool syncOnResume;
  final bool syncAfterBackup;
  final bool syncOnConfigurationChange;
  final bool periodicSyncEnabled;
  final int periodicIntervalMinutes;
  final bool requireConflictReview;

  const SyncPreferences({
    required this.syncOnLaunch,
    required this.syncOnResume,
    required this.syncAfterBackup,
    required this.syncOnConfigurationChange,
    required this.periodicSyncEnabled,
    required this.periodicIntervalMinutes,
    required this.requireConflictReview,
  });

  static const defaults = SyncPreferences(
    syncOnLaunch: true,
    syncOnResume: true,
    syncAfterBackup: true,
    syncOnConfigurationChange: true,
    periodicSyncEnabled: false,
    periodicIntervalMinutes: 15,
    requireConflictReview: true,
  );

  SyncPreferences copyWith({
    bool? syncOnLaunch,
    bool? syncOnResume,
    bool? syncAfterBackup,
    bool? syncOnConfigurationChange,
    bool? periodicSyncEnabled,
    int? periodicIntervalMinutes,
    bool? requireConflictReview,
  }) {
    return SyncPreferences(
      syncOnLaunch: syncOnLaunch ?? this.syncOnLaunch,
      syncOnResume: syncOnResume ?? this.syncOnResume,
      syncAfterBackup: syncAfterBackup ?? this.syncAfterBackup,
      syncOnConfigurationChange:
          syncOnConfigurationChange ?? this.syncOnConfigurationChange,
      periodicSyncEnabled: periodicSyncEnabled ?? this.periodicSyncEnabled,
      periodicIntervalMinutes: _normalizeInterval(
        periodicIntervalMinutes ?? this.periodicIntervalMinutes,
      ),
      requireConflictReview:
          requireConflictReview ?? this.requireConflictReview,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'syncOnLaunch': syncOnLaunch,
      'syncOnResume': syncOnResume,
      'syncAfterBackup': syncAfterBackup,
      'syncOnConfigurationChange': syncOnConfigurationChange,
      'periodicSyncEnabled': periodicSyncEnabled,
      'periodicIntervalMinutes': _normalizeInterval(periodicIntervalMinutes),
      'requireConflictReview': requireConflictReview,
    };
  }

  factory SyncPreferences.fromJson(Map<String, dynamic> json) {
    return SyncPreferences(
      syncOnLaunch: json['syncOnLaunch'] as bool? ?? defaults.syncOnLaunch,
      syncOnResume: json['syncOnResume'] as bool? ?? defaults.syncOnResume,
      syncAfterBackup:
          json['syncAfterBackup'] as bool? ?? defaults.syncAfterBackup,
      syncOnConfigurationChange:
          json['syncOnConfigurationChange'] as bool? ??
          defaults.syncOnConfigurationChange,
      periodicSyncEnabled:
          json['periodicSyncEnabled'] as bool? ?? defaults.periodicSyncEnabled,
      periodicIntervalMinutes: _normalizeInterval(
        json['periodicIntervalMinutes'] as int? ??
            defaults.periodicIntervalMinutes,
      ),
      requireConflictReview:
          json['requireConflictReview'] as bool? ??
          defaults.requireConflictReview,
    );
  }

  static int _normalizeInterval(int minutes) {
    return syncIntervalOptions.contains(minutes)
        ? minutes
        : defaults.periodicIntervalMinutes;
  }
}

final syncPreferencesServiceProvider = Provider<SyncPreferencesService>(
  (ref) => SyncPreferencesService(ref.watch(appDatabaseProvider)),
);

final syncPreferencesControllerProvider =
    AsyncNotifierProvider<SyncPreferencesController, SyncPreferences>(
      SyncPreferencesController.new,
    );

class SyncPreferencesService {
  static const _settingsKey = 'sync_preferences';

  final AppDatabase _database;

  SyncPreferencesService(this._database);

  Future<SyncPreferences> getSettings() async {
    final raw = await _readPreference(_settingsKey);
    if (raw == null || raw.trim().isEmpty) {
      return SyncPreferences.defaults;
    }

    try {
      return SyncPreferences.fromJson(
        Map<String, dynamic>.from(jsonDecode(raw) as Map),
      );
    } catch (_) {
      return SyncPreferences.defaults;
    }
  }

  Future<void> updateSettings(SyncPreferences settings) {
    return _database
        .into(_database.appPreferences)
        .insertOnConflictUpdate(
          AppPreferencesCompanion.insert(
            key: _settingsKey,
            value: jsonEncode(settings.toJson()),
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

class SyncPreferencesController extends AsyncNotifier<SyncPreferences> {
  SyncPreferencesService get _service =>
      ref.read(syncPreferencesServiceProvider);

  @override
  Future<SyncPreferences> build() {
    return _service.getSettings();
  }

  Future<void> updateWith(
    SyncPreferences Function(SyncPreferences current) transform,
  ) async {
    final current = state.asData?.value ?? await future;
    final next = transform(current);
    state = AsyncData(next);
    await _service.updateSettings(next);
  }
}
