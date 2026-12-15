import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/features/auth/application/auth_controller.dart';
import 'package:syncter/src/features/auth/data/auth_repository.dart';
import 'package:syncter/src/features/auth/data/sync_client_service.dart';
import 'package:syncter/src/features/auth/domain/user.dart';
import 'package:syncter/src/features/settings/application/pending_sign_out_provider.dart';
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

  Future<SyncClientService> pumpSignedInPushedSettings(
    WidgetTester tester,
  ) async {
    final service = authTestService(
      database,
      MockClient((request) async => http.Response('{}', 404)),
      sessionStore: seededAuthSessionStore(),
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
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  key: const ValueKey('host.open'),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const SettingsScreen(rootTab: true),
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
    return service;
  }

  Future<SyncClientService> pumpSignedInSettings(WidgetTester tester) async {
    final service = authTestService(
      database,
      MockClient((request) async => http.Response('{}', 404)),
      sessionStore: seededAuthSessionStore(),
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

    // D-02: the signed-out view shows immediately, while the call waits.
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

    await tester.tap(find.text('UNDO'));
    await tester.pump(const Duration(milliseconds: 300));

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

  Future<({SyncClientService service, _CountingAuthRepository counting})>
  pumpPaletteAndSettings(
    WidgetTester tester, {
    required AppDatabase database,
  }) async {
    final service = authTestService(
      database,
      MockClient((request) async => http.Response('{}', 404)),
      sessionStore: seededAuthSessionStore(),
    );
    final counting = _CountingAuthRepository(syncClient: service);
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
          authRepositoryProvider.overrideWithValue(counting),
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
              const SettingsScreen(rootTab: true),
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
    return (service: service, counting: counting);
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
      expect(setup.counting.logoutCalls, 0);

      await tester.tap(find.text('UNDO'));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Signed out'), findsNothing);
      expect(find.text('Sign in to sync'), findsNothing);
      expect(find.text('user@example.com'), findsOneWidget);
      expect(setup.counting.logoutCalls, 0);

      await tester.pump(const Duration(seconds: 6));
      await tester.pump();
      expect(setup.counting.logoutCalls, 0);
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
    expect(setup.counting.logoutCalls, 0);

    await tester.pump(const Duration(seconds: 5));
    await pumpUntil(
      tester,
      () => setup.counting.logoutCalls == 1,
      reason: 'The sign-out commit did not run.',
      steps: 50,
    );
    await tester.pump(const Duration(seconds: 5));

    expect(setup.counting.logoutCalls, 1);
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
    );
    final failing = _FailingAuthRepository(syncClient: service);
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
          authRepositoryProvider.overrideWithValue(failing),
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
      () => failing.logoutCalls == 1,
      reason: 'The sign-out commit did not run.',
      steps: 50,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(failing.logoutCalls, 1);
    expect(find.text('Could not sign out. Try again.'), findsOneWidget);
    expect(container.read(pendingSignOutProvider), isFalse);
    expect(find.text('user@example.com'), findsOneWidget);
    expect(await service.getAuthToken(), isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('pending state clears after commit so a later sign-in shows the account', (
    tester,
  ) async {
    final service = authTestService(
      database,
      MockClient((request) async => http.Response('{}', 404)),
      sessionStore: seededAuthSessionStore(),
    );
    final repo = _ReloginAuthRepository(syncClient: service);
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
          authRepositoryProvider.overrideWithValue(repo),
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

    await container
        .read(authControllerProvider.notifier)
        .startLogin('user@example.com', 'correct horse');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('user@example.com'), findsOneWidget);
    expect(find.text('Sign in to sync'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

class _CountingAuthRepository extends AuthRepository {
  _CountingAuthRepository({required super.syncClient});

  int logoutCalls = 0;

  @override
  Future<void> logout() async {
    logoutCalls++;
    await super.logout();
  }
}

class _FailingAuthRepository extends AuthRepository {
  _FailingAuthRepository({required super.syncClient});

  int logoutCalls = 0;

  @override
  Future<void> logout() async {
    logoutCalls++;
    throw StateError('logout failed');
  }
}

class _ReloginAuthRepository extends AuthRepository {
  _ReloginAuthRepository({required super.syncClient});

  @override
  Future<AuthLoginOutcome> startLogin(String email, String password) async {
    return const AuthLoginSuccess(
      User(id: 'user-1', email: 'user@example.com', name: 'User'),
    );
  }
}
