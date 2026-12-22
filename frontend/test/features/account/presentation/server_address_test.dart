import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/features/account/presentation/first_run_screen.dart';
import 'package:syncter/src/features/account/presentation/server_address_sheet.dart';
import 'package:syncter/src/features/auth/data/sync_client_service.dart';

import '../../auth/auth_test_environment.dart';

void main() {
  late AuthTestEnvironment environment;
  late AppDatabase database;

  setUpAll(() async => environment = await AuthTestEnvironment.create());
  tearDownAll(() => environment.dispose());
  setUp(() async => database = await environment.openDatabase());
  tearDown(() => database.close());

  Future<SyncClientService> pump(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final service = SyncClientService(
      database: database,
      httpClient: MockClient((_) async => http.Response('{}', 404)),
      sessionStore: MemoryAuthSessionStore(
        AuthSessionData(serverUrl: SyncClientService.defaultServerAddress),
      ),
      accessTokenSource: () async => null,
      accountServerSource: () async => null,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          syncClientServiceProvider.overrideWithValue(service),
        ],
        child: MaterialApp(
          theme: AppThemeBuilder.build(
            preset: AppThemeCatalog.presets.first,
            brightness: Brightness.dark,
          ),
          home: const FirstRunScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return service;
  }

  Future<void> open(WidgetTester tester) async {
    await tester.ensureVisible(find.byKey(ServerAddressKeys.link));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ServerAddressKeys.link));
    await tester.pumpAndSettle();
  }

  Future<void> save(WidgetTester tester, String address) async {
    await tester.enterText(find.byKey(ServerAddressKeys.address), address);
    await tester.pump();
    await tester.ensureVisible(find.byKey(ServerAddressKeys.save));
    await tester.tap(find.byKey(ServerAddressKeys.save));
    await tester.pumpAndSettle();
  }

  testWidgets('the first page takes the address of an own server', (
    tester,
  ) async {
    final service = await pump(tester);
    expect(find.text('Use your own server'), findsOneWidget);

    await open(tester);
    await save(tester, 'not an address');
    expect(
      find.text('Enter an address like https://syncter.example.com.'),
      findsOneWidget,
    );

    await save(tester, 'sync.example.test');
    expect(await service.getServerUrl(), 'https://sync.example.test');
    expect(find.text('Server: https://sync.example.test'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an http address warns, and an empty one goes back', (
    tester,
  ) async {
    final service = await pump(tester);

    await open(tester);
    await tester.enterText(
      find.byKey(ServerAddressKeys.address),
      'http://192.0.2.10:8080',
    );
    await tester.pump();
    expect(find.textContaining('which is not encrypted'), findsOneWidget);
    await save(tester, 'http://192.0.2.10:8080');
    expect(await service.getServerUrl(), 'http://192.0.2.10:8080');

    await open(tester);
    await save(tester, '');
    expect(
      await service.getServerUrl(),
      SyncClientService.defaultServerAddress,
    );
    expect(find.text('Use your own server'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
