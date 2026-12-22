import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/theme/appearance_settings.dart';

void main() {
  test('fresh installs follow the system theme', () async {
    final database = AppDatabase.test(NativeDatabase.memory());
    addTearDown(database.close);
    final container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(database)],
    );
    addTearDown(container.dispose);

    final settings = await container.read(
      appearanceSettingsControllerProvider.future,
    );
    expect(settings.themeMode, ThemeMode.system);
    expect(AppearanceSettings.defaults.themeMode, ThemeMode.system);
  });

  test('a saved theme choice is kept', () async {
    for (final saved in [ThemeMode.dark, ThemeMode.light]) {
      final database = AppDatabase.test(NativeDatabase.memory());
      await database
          .into(database.appPreferences)
          .insertOnConflictUpdate(
            AppPreferencesCompanion.insert(
              key: 'appearance_settings',
              value: jsonEncode({
                'presetId': AppThemePresetId.syncterMono.name,
                'themeMode': saved.name,
              }),
            ),
          );
      final container = ProviderContainer(
        overrides: [appDatabaseProvider.overrideWithValue(database)],
      );

      final settings = await container.read(
        appearanceSettingsControllerProvider.future,
      );
      expect(settings.themeMode, saved);
      container.dispose();
      await database.close();
    }
  });

  test('theme switching works through the controller for all modes', () async {
    final database = AppDatabase.test(NativeDatabase.memory());
    addTearDown(database.close);
    final container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(database)],
    );
    addTearDown(container.dispose);

    await container.read(appearanceSettingsControllerProvider.future);
    final notifier = container.read(
      appearanceSettingsControllerProvider.notifier,
    );

    for (final mode in [ThemeMode.light, ThemeMode.dark, ThemeMode.system]) {
      await notifier.updateThemeMode(mode);
      final state = container.read(appearanceSettingsControllerProvider);
      expect(state, isA<AsyncData<AppearanceSettings>>());
      expect(state.requireValue.themeMode, mode);
      final persisted = await container
          .read(appearanceSettingsServiceProvider)
          .getSettings();
      expect(persisted.themeMode, mode);
    }
  });
}
