import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/notifications/local_notification_service.dart';

// The real one loads a library that only Linux has.
class _Linux extends FlutterLocalNotificationsPlatform
    implements LinuxFlutterLocalNotificationsPlugin {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  bool hasServer = true;
  final shown = <(String?, LinuxNotificationDetails?)>[];
  DidReceiveNotificationResponseCallback? tap;

  @override
  Future<bool?> initialize({
    required LinuxInitializationSettings settings,
    DidReceiveNotificationResponseCallback? onDidReceiveNotificationResponse,
  }) async {
    tap = onDidReceiveNotificationResponse;
    return true;
  }

  @override
  Future<void> show({
    required int id,
    String? title,
    String? body,
    LinuxNotificationDetails? notificationDetails,
    String? payload,
  }) async => shown.add((title, notificationDetails));

  @override
  Future<LinuxServerCapabilities> getCapabilities() async {
    if (!hasServer) throw StateError('no notification server');
    return const LinuxServerCapabilities(
      otherCapabilities: {},
      body: true,
      bodyHyperlinks: false,
      bodyImages: false,
      bodyMarkup: false,
      iconMulti: false,
      iconStatic: true,
      persistence: true,
      sound: false,
      actions: true,
      actionIcons: false,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Linux linux;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    FlutterLocalNotificationsPlatform.instance = linux = _Linux();
  });
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test(
    'Linux shows results without a sound, and no banner per second',
    () async {
      final service = LocalNotificationService();
      expect(await service.canPostNotifications(), isTrue);

      await service.showProgress(
        notificationId: 1,
        title: 'Backing up',
        body: '10%',
        indeterminate: false,
        progress: 10,
      );
      expect(linux.shown, isEmpty);

      await service.showResult(
        notificationId: 1,
        title: 'Backup finished',
        body: '',
        success: true,
      );
      expect(linux.shown.single.$1, 'Backup finished');
      expect(linux.shown.single.$2?.suppressSound, isTrue);
    },
  );

  test('a desktop that shows no notifications says so', () async {
    linux.hasServer = false;
    expect(await LocalNotificationService().canPostNotifications(), isFalse);
  });

  test('a tap brings the window back and hands over the payload', () async {
    final service = LocalNotificationService();
    final calls = <String?>[];
    service
      ..onActivated = (() => calls.add('window'))
      ..onNotificationTap = calls.add;
    await service.ensureInitialized();
    linux.tap!(
      const NotificationResponse(
        notificationResponseType: NotificationResponseType.selectedNotification,
        payload: 'folder-sync:1',
      ),
    );
    expect(calls, ['window', 'folder-sync:1']);
  });
}
