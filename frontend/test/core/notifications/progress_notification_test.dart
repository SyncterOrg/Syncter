import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/notifications/local_notification_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('progress updates show no banner on a Mac, the result does', () async {
    const channel = MethodChannel('dexterous.com/flutter/local_notifications');
    final shown = <Map<Object?, Object?>>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'show')
        return call.method == 'initialize' ? true : null;
      final arguments = call.arguments as Map<Object?, Object?>;
      shown.add(arguments['platformSpecifics']! as Map<Object?, Object?>);
      return null;
    });
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    MacOSFlutterLocalNotificationsPlugin.registerWith();
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(channel, null);
    });

    final service = LocalNotificationService();
    await service.showProgress(
      notificationId: 1,
      title: 'Backing up',
      body: '10%',
    );
    await service.showResult(
      notificationId: 1,
      title: 'Backup finished',
      body: '',
      success: true,
    );

    expect(shown.first['presentBanner'], isFalse);
    expect(shown.first['presentAlert'], isFalse);
    expect(shown.first['presentList'], isTrue);
    expect(shown.first['interruptionLevel'], InterruptionLevel.passive.index);
    expect(shown.last['presentAlert'], isTrue);
    expect(shown.last['presentBanner'], isNot(isFalse));
  });

  test('only a problem makes a sound on Android', () async {
    const plugin = MethodChannel('dexterous.com/flutter/local_notifications');
    final importance = <String, int>{};
    final usedChannels = <String>[];
    final cancelled = <int>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(plugin, (call) async {
      final arguments = call.arguments;
      switch (call.method) {
        case 'initialize':
          return true;
        case 'createNotificationChannel':
          final channel = arguments as Map<Object?, Object?>;
          importance['${channel['id']}'] = channel['importance']! as int;
        case 'show':
          final details = (arguments as Map)['platformSpecifics'] as Map;
          usedChannels.add('${details['channelId']}');
        case 'cancel':
          cancelled.add((arguments as Map)['id'] as int);
      }
      return null;
    });
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(plugin, null);
    });

    final service = LocalNotificationService();
    await service.showProgress(
      notificationId: 1,
      title: 'Backing up',
      body: '10%',
    );
    for (final success in [true, false]) {
      await service.showResult(
        notificationId: 1,
        title: 'Backup',
        body: '',
        success: success,
      );
    }
    await service.cancel(1);

    expect(importance, {
      'backup_status': Importance.low.value,
      'backup_problems': Importance.defaultImportance.value,
    });
    expect(usedChannels, ['backup_status', 'backup_problems']);
    // Once for the progress, which the keep-running service shows.
    expect(cancelled, [1, 1]);
  });
}
