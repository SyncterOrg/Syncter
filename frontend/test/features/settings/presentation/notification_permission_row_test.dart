import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/features/auth/data/sync_client_service.dart';
import 'package:syncter/src/features/permissions/data/notification_permission_service.dart';
import 'package:syncter/src/features/permissions/domain/notification_permission.dart';
import 'package:syncter/src/features/settings/data/backup_defaults_service.dart';
import 'package:syncter/src/features/settings/presentation/settings_screen.dart';

import '../../auth/auth_test_environment.dart';

class _FakeNotificationPermissionService extends NotificationPermissionService {
  // ignore: use_super_parameters
  _FakeNotificationPermissionService(AppDatabase database, this.state)
    : super(database, platform: TargetPlatform.android);

  NotificationPermissionState state;
  int requests = 0;
  int opens = 0;

  @override
  Future<NotificationPermissionStatus> status() async =>
      NotificationPermissionStatus(state);

  @override
  Future<NotificationPermissionStatus> request() async {
    requests++;
    state = NotificationPermissionState.refused;
    return NotificationPermissionStatus(state);
  }

  @override
  Future<void> openSettings() async {
    opens++;
  }
}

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

  Future<void> pumpSettings(
    WidgetTester tester,
    _FakeNotificationPermissionService service,
  ) async {
    final client = authTestService(
      database,
      MockClient((request) async => http.Response('{}', 404)),
    );
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 1200);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          syncClientServiceProvider.overrideWithValue(client),
          notificationPermissionServiceProvider.overrideWithValue(service),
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
    await tester.pump(const Duration(milliseconds: 50));
  }

  testWidgets('notifications row: not asked, refused, allowed', (tester) async {
    final notAsked = _FakeNotificationPermissionService(
      database,
      NotificationPermissionState.notAsked,
    );
    await pumpSettings(tester, notAsked);
    expect(find.text('Backup notifications'), findsOneWidget);
    expect(find.text('Off. See progress and results.'), findsOneWidget);
    expect(find.text('TURN ON'), findsOneWidget);
    await tester.ensureVisible(find.text('Backup notifications'));
    await tester.tap(find.text('Backup notifications'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(notAsked.requests, 1);
    expect(find.text('SETTINGS'), findsOneWidget);
    expect(find.text("Off in your phone's settings."), findsOneWidget);
    await tester.tap(find.text('Backup notifications'));
    await tester.pump();
    expect(notAsked.opens, 1);
    await tester.pumpWidget(const SizedBox.shrink());

    final allowed = _FakeNotificationPermissionService(
      database,
      NotificationPermissionState.allowed,
    );
    await pumpSettings(tester, allowed);
    expect(
      find.text('On. Progress and results while backups run.'),
      findsOneWidget,
    );
    expect(find.text('TURN ON'), findsNothing);
    expect(find.text('SETTINGS'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Android that pauses unused apps gets a row to its settings', (
    tester,
  ) async {
    const channel = MethodChannel('org.syncter/storage_access');
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call.method);
      return true;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    await pumpSettings(
      tester,
      _FakeNotificationPermissionService(
        database,
        NotificationPermissionState.allowed,
      ),
    );
    await tester.ensureVisible(find.text('Pause when unused'));
    await tester.tap(find.text('Pause when unused'));
    await tester.pump();
    expect(calls, contains('openAppSettings'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('notifications row fits 320 px at 1.3x text scale', (
    tester,
  ) async {
    final service = _FakeNotificationPermissionService(
      database,
      NotificationPermissionState.refused,
    );
    final client = authTestService(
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
          syncClientServiceProvider.overrideWithValue(client),
          notificationPermissionServiceProvider.overrideWithValue(service),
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
    expect(find.text('Backup notifications'), findsOneWidget);
    expect(find.text('SETTINGS'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
