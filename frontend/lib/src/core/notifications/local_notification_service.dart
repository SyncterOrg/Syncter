import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final localNotificationServiceProvider = Provider<LocalNotificationService>((
  ref,
) {
  return LocalNotificationService();
});

/// A notification id for [key] that stays the same between runs of the app,
/// which Dart does not promise for `hashCode`.
int stableNotificationId(String key) {
  var hash = 0x811c9dc5;
  for (final code in key.codeUnits) {
    hash = ((hash ^ code) * 0x01000193) & 0x7fffffff;
  }
  return hash;
}

const _backupPayloadPrefix = 'backup:';

/// Payload of a notification that opens the page of the backup [id] when
/// tapped, or the Backup tab when [id] is empty.
String backupNotificationPayload(String id) => '$_backupPayloadPrefix$id';

class LocalNotificationService {
  static const _channelId = 'backup_status';
  static const _channelName = 'Backup Status';
  static const _channelDescription =
      'Shows queued backups, live progress, and completion updates.';
  // Android never lets an app make an existing channel louder.
  static const _problemChannelId = 'backup_problems';
  static const _problemChannelName = 'Backup and sync problems';
  static const _problemChannelDescription =
      'Tells you when a backup or a sync failed or stopped.';
  // Fixed so Windows keeps matching its toast activation entries across runs.
  static const _windowsActivationGuid = '0BE79A17-C65B-4EA6-AED0-FC6669B347DC';

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  bool _initialized = false;

  /// Called when the user taps a notification, with the payload it was
  /// posted with; for an empty-side stop it names the pair page.
  /// Set after [ensureInitialized] too: the plugin reads this field when the
  /// tap arrives, not when the handler was registered.
  void Function(String? payload)? _onNotificationTap;

  void Function(String backupId)? _onBackupTap;

  /// Called on every tap. Windows and Linux do not bring a hidden window back.
  void Function()? onActivated;

  /// A tap that arrived before a handler was registered — the launch tap of
  /// an app that was not running. Held until one is set.
  String? _pendingTapPayload;

  void Function(String? payload)? get onNotificationTap => _onNotificationTap;

  set onNotificationTap(void Function(String? payload)? handler) {
    _onNotificationTap = handler;
    _deliverHeldTap();
  }

  /// Called with the backup's id when the user taps a notification posted with
  /// [backupNotificationPayload]. The other taps go to [onNotificationTap].
  set onBackupTap(void Function(String backupId)? handler) {
    _onBackupTap = handler;
    _deliverHeldTap();
  }

  /// Holds [payload] as the tap to deliver once a handler is registered.
  /// Test seam for the launch tap [ensureInitialized] reads.
  @visibleForTesting
  void holdTapPayload(String? payload) => _deliverTap(payload);

  void _deliverTap(String? payload) {
    if (!_handleTap(payload)) _pendingTapPayload ??= payload;
  }

  void _deliverHeldTap() {
    final payload = _pendingTapPayload;
    if (payload != null && _handleTap(payload)) _pendingTapPayload = null;
  }

  /// False when nothing is registered yet for [payload].
  bool _handleTap(String? payload) {
    if (payload != null && payload.startsWith(_backupPayloadPrefix)) {
      final handler = _onBackupTap;
      handler?.call(payload.substring(_backupPayloadPrefix.length));
      return handler != null;
    }
    final handler = _onNotificationTap;
    handler?.call(payload);
    return handler != null;
  }

  /// Whether this platform shows backup notifications at all.
  bool get isSupported => _isSupported;

  bool get _isSupported {
    if (kIsWeb) return false;

    final platform = defaultTargetPlatform;
    return platform != TargetPlatform.fuchsia;
  }

  Future<void> ensureInitialized() async {
    if (_initialized || !_isSupported) return;

    final platform = defaultTargetPlatform;

    const initializationSettings = InitializationSettings(
      android: AndroidInitializationSettings('@drawable/ic_stat_syncter'),
      // Darwin initialization requests permissions by default, which shows
      // the OS prompt on first launch. Defer it to requestPermission().
      iOS: DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      ),
      macOS: DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      ),
      windows: WindowsInitializationSettings(
        appName: 'Syncter',
        appUserModelId: 'org.syncter.app',
        guid: _windowsActivationGuid,
        groupName: 'Syncter',
      ),
      linux: LinuxInitializationSettings(defaultActionName: 'Open'),
    );

    final ready = await _plugin.initialize(
      settings: initializationSettings,
      onDidReceiveNotificationResponse: (response) {
        onActivated?.call();
        _deliverTap(response.payload);
      },
    );

    if (platform == TargetPlatform.windows && ready != true) {
      throw StateError('Windows refused the notifications');
    }

    // A notification tapped while the app was not running is reported
    // through the launch details rather than the tap callback on some
    // platforms; hold it until the watcher registers its
    // handler after the first screen is up.
    try {
      final launch = await _plugin.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp ?? false) {
        _deliverTap(launch!.notificationResponse?.payload);
      }
    } on Object catch (error) {
      debugPrint('[LocalNotificationService] launch details failed: $error');
    }

    if (platform == TargetPlatform.android) {
      final androidPlugin = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      await androidPlugin?.createNotificationChannel(
        const AndroidNotificationChannel(
          _channelId,
          _channelName,
          description: _channelDescription,
          importance: Importance.low,
        ),
      );
      await androidPlugin?.createNotificationChannel(
        const AndroidNotificationChannel(
          _problemChannelId,
          _problemChannelName,
          description: _problemChannelDescription,
        ),
      );
    }

    _initialized = true;
  }

  /// Whether the OS currently allows this app to post notifications,
  /// respecting the user's system notification settings.
  Future<bool> canPostNotifications() async {
    if (!_isSupported) return false;
    final platform = defaultTargetPlatform;
    try {
      await ensureInitialized();
      if (platform == TargetPlatform.android) {
        final android = _plugin
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >();
        return await android?.areNotificationsEnabled() ?? false;
      }
      if (platform == TargetPlatform.iOS) {
        final ios = _plugin
            .resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin
            >();
        final options = await ios?.checkPermissions();
        return options != null &&
            (options.isEnabled || options.isProvisionalEnabled);
      }
      if (platform == TargetPlatform.macOS) {
        final macos = _plugin
            .resolvePlatformSpecificImplementation<
              MacOSFlutterLocalNotificationsPlugin
            >();
        final options = await macos?.checkPermissions();
        return options != null &&
            (options.isEnabled || options.isProvisionalEnabled);
      }
      if (platform == TargetPlatform.linux) {
        // Throws when no program on this desktop shows notifications.
        final linux = _plugin
            .resolvePlatformSpecificImplementation<
              LinuxFlutterLocalNotificationsPlugin
            >();
        return await linux?.getCapabilities() != null;
      }
      return true;
    } on Object catch (error) {
      debugPrint('[LocalNotificationService] permission check failed: $error');
      return false;
    }
  }

  /// Asks the OS for notification permission at a moment the user understands:
  /// when their first backup is queued. Initializing the plugin must never
  /// trigger the system prompt on first app launch.
  Future<void> requestPermission() async {
    if (!_isSupported) return;
    await ensureInitialized();

    final platform = defaultTargetPlatform;
    if (platform == TargetPlatform.android) {
      await _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.requestNotificationsPermission();
      return;
    }

    if (platform == TargetPlatform.iOS) {
      await _plugin
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >()
          ?.requestPermissions(alert: true, badge: false, sound: false);
      return;
    }

    if (platform == TargetPlatform.macOS) {
      await _plugin
          .resolvePlatformSpecificImplementation<
            MacOSFlutterLocalNotificationsPlugin
          >()
          ?.requestPermissions(alert: true, badge: false, sound: false);
    }
  }

  /// Posts a notification. Showing one is a courtesy: a system that refuses it
  /// must never stop the backup it is about.
  Future<void> _post({
    required int id,
    required String title,
    required String body,
    required NotificationDetails notificationDetails,
    String? payload,
  }) async {
    if (!_isSupported) return;
    try {
      await ensureInitialized();
      await _plugin.show(
        id: id,
        title: title,
        body: body,
        notificationDetails: notificationDetails,
        payload: payload,
      );
    } on Object catch (error) {
      debugPrint('[LocalNotificationService] not shown: ${error.runtimeType}');
    }
  }

  /// Takes the notification [id] off the screen, also one that an earlier run
  /// of the app posted.
  Future<void> cancel(int id) async {
    if (!_isSupported) return;
    try {
      await ensureInitialized();
      await _plugin.cancel(id: id);
    } on Object catch (error) {
      debugPrint(
        '[LocalNotificationService] not cancelled: ${error.runtimeType}',
      );
    }
  }

  /// Posts a quiet update about a backup that waits.
  Future<void> showQueued({
    required int notificationId,
    required String title,
    required String body,
  }) async {
    await _post(
      id: notificationId,
      title: title,
      body: body,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          _channelName,
          channelDescription: _channelDescription,
          importance: Importance.low,
          priority: Priority.low,
          category: AndroidNotificationCategory.status,
        ),
        iOS: const DarwinNotificationDetails(
          presentAlert: true,
          presentSound: false,
          presentBadge: false,
        ),
        macOS: const DarwinNotificationDetails(
          presentAlert: true,
          presentSound: false,
          presentBadge: false,
        ),
        windows: _quietWindows,
        linux: const LinuxNotificationDetails(suppressSound: true),
      ),
    );
  }

  static final _quietWindows = WindowsNotificationDetails(
    audio: WindowsNotificationAudio.silent(),
  );

  /// Updates its entry in the list without a banner: progress comes every
  /// second, and Apple has no "alert only once".
  static const _silent = DarwinNotificationDetails(
    presentAlert: false,
    presentBanner: false,
    presentList: true,
    presentSound: false,
    presentBadge: false,
    interruptionLevel: InterruptionLevel.passive,
  );

  Future<void> showProgress({
    required int notificationId,
    required String title,
    required String body,
  }) async {
    // Windows and Linux would show a new banner every second. The tray icon
    // shows the progress there.
    if (defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux) {
      return;
    }
    // KeepRunningService.kt shows it. What says that the backup waits goes.
    if (defaultTargetPlatform == TargetPlatform.android) {
      return cancel(notificationId);
    }
    await _post(
      id: notificationId,
      title: title,
      body: body,
      notificationDetails: const NotificationDetails(
        iOS: _silent,
        macOS: _silent,
      ),
    );
  }

  /// Posts how a job ended. Without [success] it is a problem that the person
  /// has to hear about.
  Future<void> showResult({
    required int notificationId,
    required String title,
    required String body,
    required bool success,
    String? payload,
  }) async {
    await _post(
      id: notificationId,
      title: title,
      body: body,
      payload: payload,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          success ? _channelId : _problemChannelId,
          success ? _channelName : _problemChannelName,
          channelDescription: success
              ? _channelDescription
              : _problemChannelDescription,
          category: AndroidNotificationCategory.status,
        ),
        iOS: const DarwinNotificationDetails(
          presentAlert: true,
          presentSound: false,
          presentBadge: false,
        ),
        macOS: const DarwinNotificationDetails(
          presentAlert: true,
          presentSound: false,
          presentBadge: false,
        ),
        windows: _quietWindows,
        linux: const LinuxNotificationDetails(suppressSound: true),
      ),
    );
  }
}
