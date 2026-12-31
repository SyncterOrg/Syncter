import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/features/auth/data/sync_client_service.dart';
import 'package:syncter/src/features/settings/data/backup_defaults_service.dart';
import 'package:syncter/src/features/settings/presentation/settings_screen.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import '../../support/text_fit.dart';
import '../auth/auth_test_environment.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await loadToneTestFonts();
  });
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
          home: const SettingsScreen(),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Backup & storage'), findsNothing);
    expect(find.text('Sign in to sync'), findsOneWidget);
    // Sync timing is hidden until signed in.
    expect(find.text('WHEN SYNCTER SYNCS'), findsNothing);
    // Compression is an advanced setting, below the everyday ones.
    expect(find.text('ADVANCED'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Default backup compression')).dy,
      greaterThan(tester.getTopLeft(find.text('APPEARANCE')).dy),
    );

    // Apple and Google want the privacy policy in the app.
    final previous = UrlLauncherPlatform.instance;
    final launcher = _FakeLauncher();
    UrlLauncherPlatform.instance = launcher;
    addTearDown(() => UrlLauncherPlatform.instance = previous);
    await tester.ensureVisible(find.text('Privacy policy'));
    await tester.tap(find.text('Privacy policy'));
    await tester.pump();
    expect(launcher.launched, 'https://syncter.com/privacy/');
    await tester.ensureVisible(find.text('Terms of use'));
    await tester.tap(find.text('Terms of use'));
    await tester.pump();
    expect(launcher.launched, 'https://syncter.com/terms/');
    expect(tester.takeException(), isNull);
  });

  testWidgets('fits 320 px at 1.3x text scale', (tester) async {
    final service = authTestService(
      database,
      MockClient((request) async => http.Response('{}', 404)),
    );
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 700);
    addTearDown(tester.view.reset);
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
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.3)),
            child: child!,
          ),
          home: const SettingsScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.takeException(), isNull);
    expectLabelNotEllipsized(tester, 'Sign in to sync');
    final subtitleFinder = find.text(
      'Optional. Same settings and locations on all devices.',
    );
    final subtitle = tester.widget<Text>(subtitleFinder);
    expect(subtitle.maxLines, 3);
    expect(
      tester.renderObject<RenderParagraph>(subtitleFinder).didExceedMaxLines,
      isFalse,
      reason: 'Sign in to sync subtitle is ellipsized',
    );
    expect(tester.takeException(), isNull);
  });
}

class _FakeLauncher extends UrlLauncherPlatform {
  String? launched;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    launched = url;
    return true;
  }

  @override
  LinkDelegate? get linkDelegate => null;
}
