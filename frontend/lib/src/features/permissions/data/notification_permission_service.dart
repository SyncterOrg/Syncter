import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../domain/notification_permission.dart';

final notificationPermissionServiceProvider =
    Provider<NotificationPermissionService>(
      (ref) => NotificationPermissionService(ref.watch(appDatabaseProvider)),
    );

/// Notification permission status, request and Settings page for Android,
/// iOS and macOS. Web, Windows and Linux ask for no notification permission
/// and report [NotificationPermissionState.notNeeded].
class NotificationPermissionService {
  NotificationPermissionService(
    this._database, {
    FlutterLocalNotificationsPlugin? plugin,
    MethodChannel storageChannel = const MethodChannel(
      'org.syncter/storage_access',
    ),
    TargetPlatform? platform,
    bool? isWeb,
  }) : _plugin = plugin ?? FlutterLocalNotificationsPlugin(),
       _storageChannel = storageChannel,
       _platform = platform ?? defaultTargetPlatform,
       _isWeb = isWeb ?? kIsWeb;

  static const _askedKey = 'notification_permission_asked';

  final AppDatabase _database;
  final FlutterLocalNotificationsPlugin _plugin;
  final MethodChannel _storageChannel;
  final TargetPlatform _platform;
  final bool _isWeb;

  bool get _isSupported =>
      !_isWeb &&
      (_platform == TargetPlatform.android ||
          _platform == TargetPlatform.iOS ||
          _platform == TargetPlatform.macOS);

  Future<NotificationPermissionStatus> status() async {
    if (!_isSupported) return const NotificationPermissionStatus.notNeeded();
    if (await _allowed()) return const NotificationPermissionStatus.allowed();
    if (await _wasAsked()) return const NotificationPermissionStatus.refused();
    return const NotificationPermissionStatus.notAsked();
  }

  /// Asks the OS. Call only after a finished backup, after a schedule is saved
  /// or from the Settings row; never at app start.
  Future<NotificationPermissionStatus> request() async {
    if (!_isSupported) return const NotificationPermissionStatus.notNeeded();
    await _markAsked();
    try {
      if (_platform == TargetPlatform.android) {
        await _plugin
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >()
            ?.requestNotificationsPermission();
      } else if (_platform == TargetPlatform.iOS) {
        await _plugin
            .resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin
            >()
            ?.requestPermissions(alert: true, badge: false, sound: false);
      } else if (_platform == TargetPlatform.macOS) {
        await _plugin
            .resolvePlatformSpecificImplementation<
              MacOSFlutterLocalNotificationsPlugin
            >()
            ?.requestPermissions(alert: true, badge: false, sound: false);
      }
    } on Object catch (error) {
      debugPrint('[NotificationPermission] request failed: $error');
    }
    return status();
  }

  Future<void> openSettings() async {
    if (!_isSupported) return;
    try {
      if (_platform == TargetPlatform.android) {
        await _storageChannel.invokeMethod<bool>('openNotificationSettings');
        return;
      }
      if (_platform == TargetPlatform.iOS) {
        await _plugin
            .resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin
            >()
            ?.openAppNotificationSettings();
        return;
      }
      if (_platform == TargetPlatform.macOS) {
        await _plugin
            .resolvePlatformSpecificImplementation<
              MacOSFlutterLocalNotificationsPlugin
            >()
            ?.openAppNotificationSettings();
      }
    } on Object catch (error) {
      debugPrint('[NotificationPermission] openSettings failed: $error');
    }
  }

  Future<bool> _allowed() async {
    try {
      if (_platform == TargetPlatform.android) {
        final android = _plugin
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >();
        return await android?.areNotificationsEnabled() ?? false;
      }
      if (_platform == TargetPlatform.iOS) {
        final ios = _plugin
            .resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin
            >();
        final options = await ios?.checkPermissions();
        return options != null &&
            (options.isEnabled || options.isProvisionalEnabled);
      }
      if (_platform == TargetPlatform.macOS) {
        final macos = _plugin
            .resolvePlatformSpecificImplementation<
              MacOSFlutterLocalNotificationsPlugin
            >();
        final options = await macos?.checkPermissions();
        return options != null &&
            (options.isEnabled || options.isProvisionalEnabled);
      }
      return false;
    } on Object catch (error) {
      debugPrint('[NotificationPermission] check failed: $error');
      return false;
    }
  }

  Future<bool> _wasAsked() async {
    final row = await (_database.select(
      _database.appPreferences,
    )..where((t) => t.key.equals(_askedKey))).getSingleOrNull();
    return row?.value == '1';
  }

  Future<void> _markAsked() {
    return _database
        .into(_database.appPreferences)
        .insertOnConflictUpdate(
          AppPreferencesCompanion.insert(key: _askedKey, value: '1'),
        );
  }
}
