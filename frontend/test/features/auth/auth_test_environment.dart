import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/features/account/application/account_status_provider.dart';
import 'package:syncter/src/features/account/data/engine_account.dart';
import 'package:syncter/src/features/auth/data/sync_client_service.dart';

const authTestServerUrl = 'https://sync.test';
const authTestEmail = 'user@example.com';
const authTestSizes = [Size(390, 844), Size(1280, 800)];

/// The token the fake engine hands to the sync client for each request. The
/// app never stores it; tests check it is read per request.
const authTestAccessToken = 'engine-test-token';

/// Creates an isolated temp directory and points path_provider at it so
/// [AppDatabase] can be opened without touching the real app data.
class AuthTestEnvironment {
  AuthTestEnvironment._(this._root, this._previousPathProvider);

  final Directory _root;
  final PathProviderPlatform _previousPathProvider;

  static Future<AuthTestEnvironment> create() async {
    final root = await Directory.systemTemp.createTemp('syncter-auth-test');
    final previous = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _TestPathProvider(root.path);
    return AuthTestEnvironment._(root, previous);
  }

  Future<AppDatabase> openDatabase() async {
    final database = AppDatabase();
    // Force schema creation before clearing leftover rows from a previous test.
    await database.customSelect('SELECT 1').get();
    await database.delete(database.syncSessions).go();
    await database.delete(database.appPreferences).go();
    return database;
  }

  Future<void> dispose() async {
    PathProviderPlatform.instance = _previousPathProvider;
    await _root.delete(recursive: true);
  }
}

class _TestPathProvider extends PathProviderPlatform {
  _TestPathProvider(this.root);

  final String root;

  @override
  Future<String?> getApplicationSupportPath() async => root;

  @override
  Future<String?> getTemporaryPath() async => root;

  @override
  Future<String?> getApplicationDocumentsPath() async => root;
}

class MemoryAuthSessionStore implements AuthSessionStore {
  MemoryAuthSessionStore([this.data]);

  AuthSessionData? data;

  @override
  Future<AuthSessionData?> read() async => data;

  @override
  Future<void> write(AuthSessionData session) async {
    data = session;
  }
}

MemoryAuthSessionStore seededAuthSessionStore() {
  return MemoryAuthSessionStore(
    const AuthSessionData(serverUrl: authTestServerUrl),
  );
}

/// A sync client whose engine token is [authTestAccessToken] unless
/// [accessTokenSource] says otherwise.
SyncClientService authTestService(
  AppDatabase database,
  http.Client client, {
  AuthSessionStore? sessionStore,
  AccessTokenSource? accessTokenSource,
  AccountServerSource? accountServerSource,
}) {
  return SyncClientService(
    database: database,
    serverUrl: authTestServerUrl,
    httpClient: client,
    sessionStore: sessionStore,
    accessTokenSource: accessTokenSource ?? () async => authTestAccessToken,
    accountServerSource: accountServerSource ?? () async => null,
  );
}

Future<void> seedAuthSession(AppDatabase database) {
  return database
      .into(database.syncSessions)
      .insertOnConflictUpdate(
        SyncSessionsCompanion.insert(
          id: const Value(1),
          serverUrl: authTestServerUrl,
        ),
      );
}

/// The engine's account status for screens under test: signed in as
/// [authTestEmail] unless [signedIn] is false.
EngineAccountStatus authTestStatus({bool signedIn = true}) {
  return EngineAccountStatus(
    vaultOpen: true,
    signedIn: signedIn,
    email: signedIn ? authTestEmail : '',
    emailVerified: true,
    bundleOpen: true,
    setupPending: false,
    mfaPending: false,
    recoveryKeyUnconfirmed: false,
  );
}

Future<void> pumpAuthScreen(
  WidgetTester tester, {
  required Widget screen,
  required Size size,
  required SyncClientService service,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        syncClientServiceProvider.overrideWithValue(service),
        engineAccountStatusProvider.overrideWith(
          (ref) async => authTestStatus(),
        ),
      ],
      child: MaterialApp(
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.dark,
        ),
        home: screen,
      ),
    ),
  );
  await tester.pump();
}

Future<void> pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  String reason = 'Condition was not met before the test timed out.',
  int steps = 250,
}) async {
  for (var step = 0; step < steps; step++) {
    if (condition()) return;
    await tester.pump(const Duration(milliseconds: 20));
  }
  fail(reason);
}

Future<void> enterAuthText(
  WidgetTester tester,
  Key fieldKey,
  String text,
) async {
  final finder = find.byKey(fieldKey);
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.enterText(finder, text);
  await tester.pump();
}

Future<void> tapAuthKey(WidgetTester tester, Key key) async {
  final finder = find.byKey(key);
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pump();
}
