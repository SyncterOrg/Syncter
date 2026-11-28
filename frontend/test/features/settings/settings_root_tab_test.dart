import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/features/auth/data/sync_client_service.dart';
import 'package:syncter/src/features/settings/data/backup_defaults_service.dart';
import 'package:syncter/src/features/settings/presentation/settings_screen.dart';

import '../auth/auth_test_environment.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AuthTestEnvironment environment;
  late AppDatabase database;

  setUpAll(() async {
    environment = await AuthTestEnvironment.create();
  });

  tearDownAll(() async {
    await environment.dispose();
  });

  setUp(() async {
    database = await environment.openDatabase();
  });

  tearDown(() async {
    await database.close();
  });

  testWidgets('root tab shows backup defaults and sync settings', (
    tester,
  ) async {
    final service = authTestService(
      database,
      MockClient((request) async => http.Response('{}', 404)),
    );

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = authTestSizes.first;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          syncClientServiceProvider.overrideWithValue(service),
          globalBackupDefaultsProvider.overrideWith(
            (ref) async => const GlobalBackupDefaults(),
          ),
        ],
        child: MaterialApp(
          theme: AppThemeBuilder.build(
            preset: AppThemeCatalog.presets.first,
            brightness: Brightness.dark,
          ),
          home: const SettingsScreen(rootTab: true),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Backup & storage'), findsNothing);
    expect(find.text('Sign in to sync'), findsOneWidget);
    // Sync timing is hidden until signed in.
    expect(find.text('When Syncter syncs'), findsNothing);
    // Compression is an advanced setting, below the everyday ones.
    expect(find.text('Advanced'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Default backup compression')).dy,
      greaterThan(tester.getTopLeft(find.text('Appearance')).dy),
    );
    expect(tester.takeException(), isNull);
  });
}
