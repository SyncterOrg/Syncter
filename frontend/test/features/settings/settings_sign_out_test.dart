import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
// ignore: depend_on_referenced_packages
import 'package:riverpod/misc.dart' show Override;
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/vault/vault_providers.dart';
import 'package:syncter/src/features/activity/application/settings_sync_job.dart';
import 'package:syncter/src/features/account/application/account_status_provider.dart';
import 'package:syncter/src/features/account/application/workspace_providers.dart';
import 'package:syncter/src/features/account/data/engine_account.dart';
import 'package:syncter/src/features/account/data/workspace_space_store.dart';
import 'package:syncter/src/features/account/presentation/sign_out_sheet.dart';
import 'package:syncter/src/features/auth/data/sync_client_service.dart';
import 'package:syncter/src/features/files/application/files_providers.dart';
import 'package:syncter/src/features/files/data/locations_service.dart';
import 'package:syncter/src/features/settings/data/backup_defaults_service.dart';
import 'package:syncter/src/features/settings/data/sync_preferences_service.dart';
import 'package:syncter/src/features/settings/presentation/settings_screen.dart';

import '../auth/auth_test_environment.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AuthTestEnvironment environment;
  late AppDatabase database;
  late _FakeEngine engine;
  late List<(String, String)> filesCalls;
  late bool filesFail;

  setUpAll(() async {
    environment = await AuthTestEnvironment.create();
  });

  tearDownAll(() async {
    await environment.dispose();
  });

  setUp(() async {
    database = await environment.openDatabase();
    engine = _FakeEngine();
    filesCalls = [];
    filesFail = false;
  });

  tearDown(() async {
    await database.close();
  });

  Future<SyncClientService> pumpSignedInSettings(
    WidgetTester tester, {
    List<Override> extraOverrides = const [],
    Size? size,
  }) async {
    final service = authTestService(
      database,
      MockClient((request) async => http.Response('{}', 404)),
      sessionStore: seededAuthSessionStore(),
      accessTokenSource: engine.accessToken,
    );

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size ?? authTestSizes.first;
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
          vaultGateControllerProvider.overrideWith(_OpenVaultGate.new),
          workspaceSpaceStoreProvider.overrideWithValue(_MemorySpaceStore()),
          locationsServiceProvider.overrideWithValue(
            LocationsService((method, payload) async {
              filesCalls.add((method, payload));
              return filesFail
                  ? {'success': false, 'code': 'IO_ERROR', 'error': 'no'}
                  : {'success': true, 'data': <String, dynamic>{}};
            }),
          ),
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

  testWidgets('sign out says what stops, then signs out at once', (
    tester,
  ) async {
    final service = await pumpSignedInSettings(tester);

    await tapSignOut(tester);
    await tester.pumpAndSettle();

    expect(find.text('Sign out of this device?'), findsOneWidget);
    expect(find.text('2 backups'), findsOneWidget);
    expect(find.text('Not in your account yet'), findsNothing);
    expect(engine.signOutCalls, 0);

    await tester.tap(find.byKey(SignOutKeys.confirm));
    await pumpUntil(
      tester,
      () => find.text('Sign out of this device?').evaluate().isEmpty,
      reason: 'The sign-out did not finish.',
    );
    await tester.pumpAndSettle();

    expect(engine.signOutCalls, 1);
    expect(filesCalls, contains(('forget', '{"all":true}')));
    expect(await service.getAuthToken(), isNull);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 5000));
    await tester.pumpAndSettle();
    expect(find.text('Sign in to sync'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('files that cannot be forgotten do not stop the sign-out', (
    tester,
  ) async {
    filesFail = true;
    final service = await pumpSignedInSettings(tester);

    await tapSignOut(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(SignOutKeys.confirm));
    await pumpUntil(
      tester,
      () => find.text('Sign out of this device?').evaluate().isEmpty,
      reason: 'The sign-out did not finish.',
    );

    expect(await service.getAuthToken(), isNull);
    expect(tester.takeException(), isNull);
  });

  group('a small phone with large text', () {
    void largeText(WidgetTester tester) {
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    }

    testWidgets('fits the sheet with backups that are only here', (
      tester,
    ) async {
      largeText(tester);
      engine.keysNotMoved = 3;
      await pumpSignedInSettings(tester, size: const Size(320, 640));

      await tapSignOut(tester);
      await tester.pumpAndSettle();

      expect(find.text('Not in your account yet'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('fits the notice of a session that ended', (tester) async {
      largeText(tester);
      engine.sessionExpired = true;
      await pumpSignedInSettings(tester, size: const Size(320, 640));

      expect(find.text('This session ended. Sign in again.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('cancel keeps the session', (tester) async {
    final service = await pumpSignedInSettings(tester);

    await tapSignOut(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('CANCEL'));
    await tester.pumpAndSettle();

    expect(engine.signOutCalls, 0);
    expect(find.text('user@example.com'), findsOneWidget);
    expect(await service.getAuthToken(), isNotNull);
  });

  testWidgets('a refused sign-out says why and keeps the person signed in', (
    tester,
  ) async {
    engine
      ..keysNotMoved = 1
      ..failSignOut = true;
    final service = await pumpSignedInSettings(tester);

    await tapSignOut(tester);
    await tester.pumpAndSettle();
    expect(find.text('Not in your account yet'), findsOneWidget);
    expect(
      find.text('1 item. Syncter saves it to your account first.'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(SignOutKeys.confirm));
    await tester.pumpAndSettle();

    expect(engine.signOutCalls, 1);
    expect(
      find.text('Connect to the internet, then sign out.'),
      findsOneWidget,
    );
    expect(filesCalls, isNot(contains(('forget', '{"all":true}'))));
    expect(await service.getAuthToken(), isNotNull);

    await tester.tap(find.text('CANCEL'));
    await tester.pumpAndSettle();
    expect(find.text('user@example.com'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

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

class _OpenVaultGate extends VaultGateController {
  @override
  VaultGateState build() => VaultGateState.unlocked;

  @override
  Future<void> refresh() async {}
}

class _MemorySpaceStore implements WorkspaceSpaceStore {
  String value = '';

  @override
  Future<String> read() async => value;

  @override
  Future<void> write(String workspaceId) async => value = workspaceId;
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
  Future<void> run({bool pushLocalRepositories = false}) async {
    runs++;
  }
}

/// Stands in for the engine's account state. The sync client reads its token
/// per request, and sign-out clears the signed-in state.
class _FakeEngine {
  bool signedIn = true;
  bool sessionExpired = false;
  bool failSignOut = false;
  int keysNotMoved = 0;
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
    sessionExpired: sessionExpired,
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
    if (export == 'AccountSignOutCheck') {
      return {
        'success': true,
        'exit_code': 0,
        'data': {
          'signedIn': true,
          'backupsStopping': 2,
          'keysNotMoved': keysNotMoved,
        },
      };
    }
    if (export != 'AccountSignOutThisDevice') {
      return {'success': true, 'exit_code': 0, 'data': <String, dynamic>{}};
    }
    signOutCalls++;
    if (failSignOut) {
      return {
        'success': false,
        'exit_code': 1,
        'code': 'keys_not_moved',
        'error': 'Connect to the internet, then sign out.',
      };
    }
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
