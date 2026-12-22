import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/features/permissions/data/notification_permission_service.dart';
import 'package:syncter/src/features/permissions/domain/notification_permission.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const pluginChannel = MethodChannel(
    'dexterous.com/flutter/local_notifications',
  );
  const storageChannel = MethodChannel('org.syncter/storage_access');
  final pluginCalls = <MethodCall>[];
  final storageCalls = <MethodCall>[];
  late AppDatabase db;
  bool enabled = false;
  bool grantOnRequest = true;

  NotificationPermissionService service(TargetPlatform platform) =>
      NotificationPermissionService(
        db,
        platform: platform,
        storageChannel: storageChannel,
      );

  setUp(() {
    db = AppDatabase.test(NativeDatabase.memory());
    pluginCalls.clear();
    storageCalls.clear();
    enabled = false;
    grantOnRequest = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pluginChannel, (call) async {
          pluginCalls.add(call);
          switch (call.method) {
            case 'areNotificationsEnabled':
              return enabled;
            case 'requestNotificationsPermission':
              if (grantOnRequest) enabled = true;
              return enabled;
            case 'checkPermissions':
              return {
                'isEnabled': enabled,
                'isAlertEnabled': enabled,
                'isBadgeEnabled': enabled,
                'isSoundEnabled': enabled,
                'isProvisionalEnabled': false,
              };
            case 'requestPermissions':
              if (grantOnRequest) enabled = true;
              return enabled;
            case 'openAppNotificationSettings':
              return true;
          }
          return null;
        });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storageChannel, (call) async {
          storageCalls.add(call);
          if (call.method == 'openNotificationSettings') return true;
          return null;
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

  void usePlatform(TargetPlatform platform) {
    debugDefaultTargetPlatformOverride = platform;
    switch (platform) {
      case TargetPlatform.android:
        AndroidFlutterLocalNotificationsPlugin.registerWith();
      case TargetPlatform.iOS:
        IOSFlutterLocalNotificationsPlugin.registerWith();
      case TargetPlatform.macOS:
        MacOSFlutterLocalNotificationsPlugin.registerWith();
      default:
        break;
    }
  }

  test('web and desktop without permissions report not needed', () async {
    for (final platform in [TargetPlatform.linux, TargetPlatform.windows]) {
      final s = service(platform);
      expect((await s.status()).state, NotificationPermissionState.notNeeded);
      expect((await s.request()).state, NotificationPermissionState.notNeeded);
      await s.openSettings();
    }
    final web = NotificationPermissionService(
      db,
      platform: TargetPlatform.android,
      isWeb: true,
    );
    expect((await web.status()).state, NotificationPermissionState.notNeeded);
    expect(pluginCalls, isEmpty);
    expect(storageCalls, isEmpty);
  });

  test('Android not asked, allowed, then taken away later', () async {
    usePlatform(TargetPlatform.android);
    final s = service(TargetPlatform.android);
    expect((await s.status()).state, NotificationPermissionState.notAsked);

    final allowed = await s.request();
    expect(allowed.state, NotificationPermissionState.allowed);
    expect(
      pluginCalls.map((call) => call.method),
      contains('requestNotificationsPermission'),
    );

    // Still allowed on next check.
    expect((await s.status()).state, NotificationPermissionState.allowed);

    // Access taken away in system settings.
    enabled = false;
    final takenAway = await s.status();
    expect(takenAway.state, NotificationPermissionState.refused);
    expect(takenAway.needsAction, isTrue);
    expect(takenAway.actionLabel, 'Settings');

    await s.openSettings();
    expect(storageCalls.last.method, 'openNotificationSettings');
  });

  test(
    'Android refused for good stays refused until enabled in settings',
    () async {
      usePlatform(TargetPlatform.android);
      grantOnRequest = false;
      final s = service(TargetPlatform.android);
      expect((await s.status()).state, NotificationPermissionState.notAsked);
      final refused = await s.request();
      expect(refused.state, NotificationPermissionState.refused);
      expect(refused.rowSubtitle, "Off in your phone's settings.");
      expect((await s.status()).state, NotificationPermissionState.refused);

      enabled = true;
      final fixed = await s.status();
      expect(fixed.state, NotificationPermissionState.allowed);
      expect(fixed.actionLabel, isNull);
    },
  );

  test('iOS not asked, allowed, refused, open settings', () async {
    usePlatform(TargetPlatform.iOS);
    final s = service(TargetPlatform.iOS);
    expect((await s.status()).state, NotificationPermissionState.notAsked);
    expect((await s.request()).state, NotificationPermissionState.allowed);
    await s.openSettings();
    expect(pluginCalls.last.method, 'openAppNotificationSettings');
  });

  test('macOS refused after request and recovers from settings', () async {
    usePlatform(TargetPlatform.macOS);
    grantOnRequest = false;
    final s = service(TargetPlatform.macOS);
    expect((await s.status()).state, NotificationPermissionState.notAsked);
    expect((await s.request()).state, NotificationPermissionState.refused);
    await s.openSettings();
    expect(pluginCalls.last.method, 'openAppNotificationSettings');
    enabled = true;
    expect((await s.status()).state, NotificationPermissionState.allowed);
  });

  test('row copy matches wording', () {
    expect(
      const NotificationPermissionStatus.notAsked().rowSubtitle,
      'Off. See progress and results.',
    );
    expect(
      const NotificationPermissionStatus.notAsked().actionLabel,
      'Turn on',
    );
    expect(
      const NotificationPermissionStatus.refused().rowSubtitle,
      "Off in your phone's settings.",
    );
    expect(
      const NotificationPermissionStatus.refused().actionLabel,
      'Settings',
    );
    expect(
      const NotificationPermissionStatus.allowed().rowSubtitle,
      'On. Progress and results while backups run.',
    );
    expect(const NotificationPermissionStatus.allowed().actionLabel, isNull);
  });
}
