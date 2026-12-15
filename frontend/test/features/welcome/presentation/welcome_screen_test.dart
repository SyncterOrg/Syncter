import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/features/welcome/presentation/welcome_screen.dart';

void main() {
  testWidgets('shows the two doors and the existing-backup link', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.dark,
        ),
        home: const WelcomeScreen(),
      ),
    );
    await tester.pump();

    expect(find.text('Set up your first backup.'), findsOneWidget);
    expect(
      find.text('Step 1 of 3 · Choose where your backups are kept.'),
      findsOneWidget,
    );
    expect(find.text('Cloud storage'), findsOneWidget);
    expect(find.text('Connect an existing backup'), findsOneWidget);

    // On a phone the cloud door comes first.
    final cloudTop = tester.getTopLeft(find.text('Cloud storage')).dy;
    final deviceTop = tester.getTopLeft(find.text('This phone')).dy;
    expect(cloudTop, lessThan(deviceTop));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'desktop gate lays the doors side by side without layout errors',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 900);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppThemeBuilder.build(
            preset: AppThemeCatalog.presets.first,
            brightness: Brightness.dark,
          ),
          home: const WelcomeScreen(),
        ),
      );
      await tester.pump();

      // The desktop column widens the doors into a two-column row.
      final device = tester.getRect(find.text('This Mac'));
      final cloud = tester.getRect(find.text('Cloud storage'));
      expect(device.top, cloud.top);
      expect(device.left, lessThan(cloud.left));
      expect(tester.takeException(), isNull);
    },
  );
}
