import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/app.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/theme/appearance_settings.dart';

class _FixedAppearanceController extends AppearanceSettingsController {
  _FixedAppearanceController(this.value);

  final AppearanceSettings value;

  @override
  Future<AppearanceSettings> build() async => value;
}

Future<SystemUiOverlayStyle> _pumpStyle(
  WidgetTester tester, {
  required ThemeMode themeMode,
  required Brightness platformBrightness,
}) async {
  tester.platformDispatcher.platformBrightnessTestValue = platformBrightness;
  addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
  final database = AppDatabase.test(NativeDatabase.memory());
  addTearDown(database.close);
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        appearanceSettingsControllerProvider.overrideWith(
          () => _FixedAppearanceController(
            AppearanceSettings(
              presetId: AppThemePresetId.syncterMono,
              themeMode: themeMode,
            ),
          ),
        ),
      ],
      child: const MyApp(),
    ),
  );
  await tester.pump();
  // Let MaterialApp's theme animation settle after the saved mode loads.
  await tester.pump(const Duration(milliseconds: 400));
  final regions = tester
      .widgetList<AnnotatedRegion<SystemUiOverlayStyle>>(
        find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
      )
      .toList();
  expect(regions, isNotEmpty);
  return regions.first.value;
}

void main() {
  testWidgets('dark theme keeps light system bar icons on the black canvas', (
    tester,
  ) async {
    final style = await _pumpStyle(
      tester,
      themeMode: ThemeMode.dark,
      // The saved theme wins over a light system appearance.
      platformBrightness: Brightness.light,
    );
    expect(style.statusBarColor, Colors.transparent);
    expect(style.statusBarIconBrightness, Brightness.light);
    expect(style.statusBarBrightness, Brightness.dark);
    expect(style.systemStatusBarContrastEnforced, isFalse);
    expect(style.systemNavigationBarColor, const Color(0xFF000000));
    expect(style.systemNavigationBarIconBrightness, Brightness.light);
    expect(style.systemNavigationBarDividerColor, Colors.transparent);
    expect(style.systemNavigationBarContrastEnforced, isFalse);
  });

  testWidgets('light theme keeps dark system bar icons on the white canvas', (
    tester,
  ) async {
    final style = await _pumpStyle(
      tester,
      themeMode: ThemeMode.light,
      // The saved theme wins over a dark system appearance.
      platformBrightness: Brightness.dark,
    );
    expect(style.statusBarColor, Colors.transparent);
    expect(style.statusBarIconBrightness, Brightness.dark);
    expect(style.statusBarBrightness, Brightness.light);
    expect(style.systemStatusBarContrastEnforced, isFalse);
    expect(style.systemNavigationBarColor, const Color(0xFFFFFFFF));
    expect(style.systemNavigationBarIconBrightness, Brightness.dark);
    expect(style.systemNavigationBarDividerColor, Colors.transparent);
    expect(style.systemNavigationBarContrastEnforced, isFalse);
  });

  testWidgets('system theme follows the platform brightness', (tester) async {
    final darkStyle = await _pumpStyle(
      tester,
      themeMode: ThemeMode.system,
      platformBrightness: Brightness.dark,
    );
    expect(darkStyle.statusBarIconBrightness, Brightness.light);
    expect(darkStyle.statusBarBrightness, Brightness.dark);
    expect(darkStyle.systemNavigationBarColor, const Color(0xFF000000));
    expect(darkStyle.systemNavigationBarIconBrightness, Brightness.light);

    final lightStyle = await _pumpStyle(
      tester,
      themeMode: ThemeMode.system,
      platformBrightness: Brightness.light,
    );
    expect(lightStyle.statusBarIconBrightness, Brightness.dark);
    expect(lightStyle.statusBarBrightness, Brightness.light);
    expect(lightStyle.systemNavigationBarColor, const Color(0xFFFFFFFF));
    expect(lightStyle.systemNavigationBarIconBrightness, Brightness.dark);
  });
}
