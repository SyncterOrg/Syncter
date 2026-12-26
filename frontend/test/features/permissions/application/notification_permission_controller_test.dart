import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/features/permissions/application/notification_permission_controller.dart';
import 'package:syncter/src/features/permissions/data/notification_permission_service.dart';
import 'package:syncter/src/features/permissions/domain/notification_permission.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const pluginChannel = MethodChannel(
    'dexterous.com/flutter/local_notifications',
  );
  const storageChannel = MethodChannel('org.syncter/storage_access');
  final calls = <MethodCall>[];
  late AppDatabase db;
  bool enabled = false;
  bool grantOnRequest = true;

  Future<void> pumpUntil(bool Function() check) async {
    for (var i = 0; i < 100 && !check(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    expect(check(), isTrue);
  }

  ProviderContainer container() {
    final service = NotificationPermissionService(
      db,
      platform: TargetPlatform.android,
      storageChannel: storageChannel,
    );
    final c = ProviderContainer(
      overrides: [
        notificationPermissionServiceProvider.overrideWithValue(service),
      ],
    );
    addTearDown(c.dispose);
    c.listen(notificationPermissionControllerProvider, (_, _) {});
    return c;
  }

  setUp(() {
    db = AppDatabase.test(NativeDatabase.memory());
    calls.clear();
    enabled = false;
    grantOnRequest = true;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pluginChannel, (call) async {
          calls.add(call);
          switch (call.method) {
            case 'areNotificationsEnabled':
              return enabled;
            case 'requestNotificationsPermission':
              if (grantOnRequest) enabled = true;
              return enabled;
            case 'openAppNotificationSettings':
              return true;
          }
          return null;
        });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storageChannel, (call) async {
          calls.add(call);
          return true;
        });
  });

  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pluginChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storageChannel, null);
    await db.close();
  });

  test('build only reads status and never asks at start', () async {
    final c = container();
    final status = await c.read(
      notificationPermissionControllerProvider.future,
    );
    expect(status.state, NotificationPermissionState.notAsked);
    expect(
      calls.where((call) => call.method == 'requestNotificationsPermission'),
      isEmpty,
    );
  });

  test('explicit request is allowed and prompt is shown once', () async {
    final c = container();
    await c.read(notificationPermissionControllerProvider.future);
    final notifier = c.read(notificationPermissionControllerProvider.notifier);
    await notifier.requestPermission();
    expect(
      c.read(notificationPermissionControllerProvider).value?.state,
      NotificationPermissionState.allowed,
    );
    expect(
      calls.where((call) => call.method == 'requestNotificationsPermission'),
      hasLength(1),
    );
  });

  test('a person who refused is not asked again by itself', () async {
    grantOnRequest = false;
    final notifier = container().read(
      notificationPermissionControllerProvider.notifier,
    );
    await notifier.requestPermission(onlyOnce: true);
    await notifier.requestPermission(onlyOnce: true);
    expect(
      calls.where((call) => call.method == 'requestNotificationsPermission'),
      hasLength(1),
    );
  });

  test('refused, then opened settings and allowed on resume', () async {
    grantOnRequest = false;
    final c = container();
    await c.read(notificationPermissionControllerProvider.future);
    final notifier = c.read(notificationPermissionControllerProvider.notifier);
    await notifier.requestPermission();
    expect(
      c.read(notificationPermissionControllerProvider).value?.state,
      NotificationPermissionState.refused,
    );

    await notifier.openSettings();
    expect(
      calls.where((call) => call.method == 'openNotificationSettings'),
      isNotEmpty,
    );

    enabled = true;
    final binding = TestWidgetsFlutterBinding.instance;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await pumpUntil(
      () =>
          c.read(notificationPermissionControllerProvider).value?.state ==
          NotificationPermissionState.allowed,
    );
  });

  test('allowed then taken away shows refused', () async {
    enabled = true;
    final c = container();
    await c.read(notificationPermissionControllerProvider.future);
    expect(
      c.read(notificationPermissionControllerProvider).value?.state,
      NotificationPermissionState.allowed,
    );
    final notifier = c.read(notificationPermissionControllerProvider.notifier);
    await notifier.requestPermission();
    enabled = false;
    await notifier.refreshStatus();
    expect(
      c.read(notificationPermissionControllerProvider).value?.state,
      NotificationPermissionState.refused,
    );
  });
}
