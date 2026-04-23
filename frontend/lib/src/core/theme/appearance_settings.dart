import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../database/app_database.dart';
import 'app_theme.dart';

@immutable
class AppearanceSettings {
  final AppThemePresetId presetId;
  final ThemeMode themeMode;

  const AppearanceSettings({required this.presetId, required this.themeMode});

  static const defaults = AppearanceSettings(
    presetId: AppThemePresetId.obsidianGraphite,
    themeMode: ThemeMode.dark,
  );

  AppearanceSettings copyWith({
    AppThemePresetId? presetId,
    ThemeMode? themeMode,
  }) {
    return AppearanceSettings(
      presetId: presetId ?? this.presetId,
      themeMode: themeMode ?? this.themeMode,
    );
  }

  Map<String, dynamic> toJson() {
    return {'presetId': presetId.name, 'themeMode': themeMode.name};
  }

  factory AppearanceSettings.fromJson(Map<String, dynamic> json) {
    final presetName = json['presetId'] as String?;
    final modeName = json['themeMode'] as String?;

    return AppearanceSettings(
      presetId: AppThemePresetId.values.firstWhere(
        (value) => value.name == presetName,
        orElse: () => defaults.presetId,
      ),
      themeMode: ThemeMode.values.firstWhere(
        (value) => value.name == modeName,
        orElse: () => defaults.themeMode,
      ),
    );
  }
}

final appearanceSettingsServiceProvider = Provider<AppearanceSettingsService>(
  (ref) => AppearanceSettingsService(ref.watch(appDatabaseProvider)),
);

final appearanceSettingsControllerProvider =
    AsyncNotifierProvider<AppearanceSettingsController, AppearanceSettings>(
      AppearanceSettingsController.new,
    );

class AppearanceSettingsService {
  static const _settingsKey = 'appearance_settings';

  final AppDatabase _database;

  AppearanceSettingsService(this._database);

  Future<AppearanceSettings> getSettings() async {
    final raw = await _readPreference(_settingsKey);
    if (raw == null || raw.trim().isEmpty) {
      return AppearanceSettings.defaults;
    }

    try {
      return AppearanceSettings.fromJson(
        Map<String, dynamic>.from(jsonDecode(raw) as Map),
      );
    } catch (_) {
      return AppearanceSettings.defaults;
    }
  }

  Future<void> updateSettings(AppearanceSettings settings) {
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

class AppearanceSettingsController extends AsyncNotifier<AppearanceSettings> {
  AppearanceSettingsService get _service =>
      ref.read(appearanceSettingsServiceProvider);

  @override
  Future<AppearanceSettings> build() {
    return _service.getSettings();
  }

  Future<void> updatePreset(AppThemePresetId presetId) async {
    final current = state.asData?.value ?? await future;
    final next = current.copyWith(presetId: presetId);
    state = AsyncData(next);
    await _service.updateSettings(next);
  }

  Future<void> updateThemeMode(ThemeMode themeMode) async {
    final current = state.asData?.value ?? await future;
    final next = current.copyWith(themeMode: themeMode);
    state = AsyncData(next);
    await _service.updateSettings(next);
  }
}
