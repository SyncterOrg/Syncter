import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
// ignore: depend_on_referenced_packages
import 'package:riverpod/misc.dart' show Override;
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/features/activity/application/settings_sync_job.dart';
import 'package:syncter/src/features/account/application/account_status_provider.dart';
import 'package:syncter/src/features/account/data/engine_account.dart';
import 'package:syncter/src/features/auth/data/sync_client_service.dart';
import 'package:syncter/src/features/settings/application/pending_sign_out_provider.dart';
import 'package:syncter/src/features/settings/data/backup_defaults_service.dart';
import 'package:syncter/src/features/settings/data/sync_preferences_service.dart';
import 'package:syncter/src/features/settings/presentation/settings_screen.dart';

import '../auth/auth_test_environment.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AuthTestEnvironment environment;
  late AppDatabase database;
  late _FakeEngine engine;

  setUpAll(() async {
    environment = await AuthTestEnvironment.create();
  });

  tearDownAll(() async {
    await environment.dispose();
  });

  setUp(() async {
    database = await environment.openDatabase();
    engine = _FakeEngine();
  });

  tearDown(() async {
    await database.close();
  });

  Future<SyncClientService> pumpSignedInPushedSettings(
    WidgetTester tester,
  ) async {
    final service = authTestService(
      database,
      MockClient((request) async => http.Response('{}', 404)),
      sessionStore: seededAuthSessionStore(),
      accessTokenSource: engine.accessToken,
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
          ...engine.overrides(),
          globalBackupDefaultsProvider.overrideWith(
            (ref) async => const GlobalBackupDefaults(),
          ),
        ],
        child: MaterialApp(
          theme: AppThemeBuilder.build(
            preset: AppThemeCatalog.presets.first,
            brightness: Brightness.dark,
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  key: const ValueKey('host.open'),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const SettingsScreen(),
                    ),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('host.open')));
    await pumpUntil(
      tester,
      () => find.text('user@example.com').evaluate().isNotEmpty,
      reason: 'The signed-in settings did not load.',
    );
    // Let the 280 ms page slide finish before the test taps on the page.
    await tester.pump(const Duration(milliseconds: 300));
    return service;
  }

  Future<SyncClientService> pumpSignedInSettings(
    WidgetTester tester, {
    List<Override> extraOverrides = const [],
  }) async {
    final service = authTestService(
      database,
      MockClient((request) async => http.Response('{}', 404)),
      sessionStore: seededAuthSessionStore(),
      accessTokenSource: engine.accessToken,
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
          ...engine.overrides(),
          globalBackupDefaultsProvider.overrideWith(
            (ref) async => const GlobalBackupDefaults(),
          ),
          ...extraOverrides,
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
    await pumpUntil(
      tester,
      () => find.text('user@example.com').evaluate().isNotEmpty,
      reason: 'The signed-in settings did not load.',
    );
    return service;
  }

  Future<void> tapSignOut(WidgetTester tester) async {
    final signOut = find.text('Sign out');
    await tester.scrollUntilVisible(
      signOut,
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(signOut);
    await tester.pump();
    await tester.tap(signOut);
    await tester.pump();
  }

  testWidgets('sign out acts at once and commits when the toast expires', (
    tester,
  ) async {
    final service = await pumpSignedInSettings(tester);

    await tapSignOut(tester);

    // The signed-out view shows immediately, while the call waits.
    expect(find.text('Signed out'), findsOneWidget);
    expect(find.text('Sign in to sync'), findsOneWidget);
    expect(await service.getAuthToken(), isNotNull);

    await tester.pump(const Duration(seconds: 5));
    await pumpUntil(
      tester,
      () => true,
      reason: 'The undo window should elapse without an error.',
      steps: 20,
    );
    await pumpUntil(
      tester,
      () => find.text('Signed out').evaluate().isEmpty,
      reason: 'The sign-out toast did not close.',
      steps: 50,
    );

    expect(await service.getAuthToken(), isNull);
    expect(find.text('Sign in to sync'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('undo keeps the session', (tester) async {
    final service = await pumpSignedInSettings(tester);

    await tapSignOut(tester);
    expect(find.text('Signed out'), findsOneWidget);

    // The toast slides in over 240 ms; tap Undo once it has landed.
    await tester.pump(const Duration(milliseconds: 240));
    await tester.tap(find.text('UNDO'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 240));

    expect(find.text('user@example.com'), findsOneWidget);
    expect(find.text('Signed out'), findsNothing);

    await tester.pump(const Duration(seconds: 6));
    await tester.pump();

    expect(await service.getAuthToken(), isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('sign-out commits once after leaving the screen', (tester) async {
    final service = await pumpSignedInPushedSettings(tester);

    await tapSignOut(tester);
    expect(find.text('Signed out'), findsOneWidget);
    expect(find.text('Sign in to sync'), findsOneWidget);
    expect(await service.getAuthToken(), isNotNull);

    // Leaving the screen during the undo window must still commit the
    // confirmed sign-out when the toast expires.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsNothing);

    await tester.pump(const Duration(seconds: 5));
    await pumpUntil(
      tester,
      () => true,
      reason: 'The undo window should elapse without an error.',
      steps: 20,
    );
    await tester.pump(const Duration(seconds: 5));

    expect(await service.getAuthToken(), isNull);
    expect(tester.takeException(), isNull);
  });

  Future<({SyncClientService service})> pumpPaletteAndSettings(
    WidgetTester tester, {
    required AppDatabase database,
  }) async {
    final service = authTestService(
      database,
      MockClient((request) async => http.Response('{}', 404)),
      sessionStore: seededAuthSessionStore(),
      accessTokenSource: engine.accessToken,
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
          ...engine.overrides(),
          globalBackupDefaultsProvider.overrideWith(
            (ref) async => const GlobalBackupDefaults(),
          ),
        ],
        child: MaterialApp(
          theme: AppThemeBuilder.build(
            preset: AppThemeCatalog.presets.first,
            brightness: Brightness.dark,
          ),
          home: Stack(
            children: [
              const SettingsScreen(),
              Positioned(
                right: 8,
                bottom: 8,
                child: Builder(
                  builder: (context) => TextButton(
                    key: const ValueKey('palette.signOut'),
                    onPressed: () =>
                        startPendingSignOut(context, logPrefix: 'PaletteTest'),
                    child: const Text('Palette sign out'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await pumpUntil(
      tester,
      () => find.text('user@example.com').evaluate().isNotEmpty,
      reason: 'The signed-in settings did not load.',
    );
    return (service: service);
  }

  testWidgets(
    'palette sign out shows Settings signed out during the undo window; Undo restores it',
    (tester) async {
      final setup = await pumpPaletteAndSettings(tester, database: database);

      await tester.tap(find.byKey(const ValueKey('palette.signOut')));
      await tester.pump();

      expect(find.text('Signed out'), findsOneWidget);
      expect(find.text('Sign in to sync'), findsOneWidget);
      expect(find.text('user@example.com'), findsNothing);
      expect(await setup.service.getAuthToken(), isNotNull);
      expect(engine.signOutCalls, 0);

      // The toast slides in over 240 ms; tap Undo once it has landed.
      await tester.pump(const Duration(milliseconds: 240));
      await tester.tap(find.text('UNDO'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 240));

      expect(find.text('Signed out'), findsNothing);
      expect(find.text('Sign in to sync'), findsNothing);
      expect(find.text('user@example.com'), findsOneWidget);
      expect(engine.signOutCalls, 0);

      await tester.pump(const Duration(seconds: 6));
      await tester.pump();
      expect(engine.signOutCalls, 0);
      expect(await setup.service.getAuthToken(), isNotNull);
    },
  );

  testWidgets('palette sign out commits exactly once even when tapped twice', (
    tester,
  ) async {
    final setup = await pumpPaletteAndSettings(tester, database: database);

    await tester.tap(find.byKey(const ValueKey('palette.signOut')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('palette.signOut')));
    await tester.pump();

    expect(find.text('Signed out'), findsOneWidget);
    expect(engine.signOutCalls, 0);

    await tester.pump(const Duration(seconds: 5));
    await pumpUntil(
      tester,
      () => engine.signOutCalls == 1,
      reason: 'The sign-out commit did not run.',
      steps: 50,
    );
    await tester.pump(const Duration(seconds: 5));

    expect(engine.signOutCalls, 1);
    expect(await setup.service.getAuthToken(), isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed sign out resets the pending state and shows the toast', (
    tester,
  ) async {
    final service = authTestService(
      database,
      MockClient((request) async => http.Response('{}', 404)),
      sessionStore: seededAuthSessionStore(),
      accessTokenSource: engine.accessToken,
    );
    engine.failSignOut = true;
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
          ...engine.overrides(),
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
    await pumpUntil(
      tester,
      () => find.text('user@example.com').evaluate().isNotEmpty,
      reason: 'The signed-in settings did not load.',
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(SettingsScreen)),
      listen: false,
    );

    await tapSignOut(tester);
    expect(find.text('Signed out'), findsOneWidget);
    expect(container.read(pendingSignOutProvider), isTrue);
    expect(find.text('user@example.com'), findsNothing);

    await tester.pump(const Duration(seconds: 5));
    await pumpUntil(
      tester,
      () => engine.signOutCalls == 1,
      reason: 'The sign-out commit did not run.',
      steps: 50,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(engine.signOutCalls, 1);
    expect(find.text('Could not sign out. Try again.'), findsOneWidget);
    expect(container.read(pendingSignOutProvider), isFalse);
    expect(find.text('user@example.com'), findsOneWidget);
    expect(await service.getAuthToken(), isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'pending state clears after commit so a later sign-in shows the account',
    (tester) async {
      final service = authTestService(
        database,
        MockClient((request) async => http.Response('{}', 404)),
        sessionStore: seededAuthSessionStore(),
        accessTokenSource: engine.accessToken,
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
            ...engine.overrides(),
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
      await pumpUntil(
        tester,
        () => find.text('user@example.com').evaluate().isNotEmpty,
        reason: 'The signed-in settings did not load.',
      );
      final container = ProviderScope.containerOf(
        tester.element(find.byType(SettingsScreen)),
        listen: false,
      );

      await tapSignOut(tester);
      await tester.pump(const Duration(seconds: 5));
      await pumpUntil(
        tester,
        () => !container.read(pendingSignOutProvider),
        reason: 'The pending sign-out state did not clear.',
        steps: 50,
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(container.read(pendingSignOutProvider), isFalse);
      expect(find.text('Sign in to sync'), findsOneWidget);

      engine.signedIn = true;
      container.invalidate(engineAccountStatusProvider);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('user@example.com'), findsOneWidget);
      expect(find.text('Sign in to sync'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Sync now runs the Syncing settings job', (tester) async {
    final job = _RecordingSettingsSyncJob();
    await pumpSignedInSettings(
      tester,
      extraOverrides: [
        settingsSyncJobProvider.overrideWith(() => job),
        syncPreferencesControllerProvider.overrideWith(
          _TestSyncPreferencesController.new,
        ),
      ],
    );
    await pumpUntil(
      tester,
      () => find.text('Sync now').evaluate().isNotEmpty,
      reason: 'The sync timing section did not load.',
    );

    final syncNow = find.text('Sync now');
    await tester.scrollUntilVisible(
      syncNow,
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(syncNow);
    await tester.pump();
    await tester.tap(syncNow);
    await tester.pump();

    expect(job.runs, 1);
    expect(tester.takeException(), isNull);
  });
}

class _TestSyncPreferencesController extends SyncPreferencesController {
  @override
  Future<SyncPreferences> build() async => SyncPreferences.defaults;
}

class _RecordingSettingsSyncJob extends SettingsSyncJob {
  int runs = 0;

  @override
  bool build() => false;

  @override
  Future<void> run({
    bool pushLocalRepositories = false,
  }) async {
    runs++;
  }
}

/// Stands in for the engine's account state. The sync client reads its token
/// per request, and sign-out clears the signed-in state.
class _FakeEngine {
  bool signedIn = true;
  bool failSignOut = false;
  int signOutCalls = 0;

  Future<String?> accessToken() async => signedIn ? authTestAccessToken : null;

  EngineAccountStatus get status => EngineAccountStatus(
    vaultOpen: true,
    signedIn: signedIn,
    email: signedIn ? 'user@example.com' : '',
    emailVerified: true,
    bundleOpen: true,
    setupPending: false,
    mfaPending: false,
    recoveryKeyUnconfirmed: false,
  );

  Future<Map<String, dynamic>> call(
    String export,
    Map<String, dynamic> input,
  ) async {
    if (export == 'AccountTwoStepStatus') {
      return {
        'success': true,
        'exit_code': 0,
        'data': {
          'enabled': true,
          'totpEnabled': true,
          'emailEnabled': false,
          'deviceEnabled': false,
          'recoveryCodesRemaining': 8,
        },
      };
    }
    if (export != 'AccountSignOutThisDevice') {
      return {'success': true, 'exit_code': 0, 'data': <String, dynamic>{}};
    }
    signOutCalls++;
    if (failSignOut) throw StateError('sign out failed');
    signedIn = false;
    return {'success': true, 'exit_code': 0, 'data': <String, dynamic>{}};
  }

  List<Override> overrides() => [
    engineAccountProvider.overrideWithValue(
      EngineAccount(
        serverUrl: () async => authTestServerUrl,
        platform: 'macos',
        call: call,
      ),
    ),
    engineAccountStatusProvider.overrideWith((ref) async => status),
  ];
}
