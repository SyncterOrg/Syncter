import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../data/notification_permission_service.dart';
import '../domain/notification_permission.dart';

part 'notification_permission_controller.g.dart';

/// Notification permission state for Settings and permission banners.
///
/// [build] only reads the current state. It never asks for permission:
/// notifications are asked after the first finished backup, after a schedule is
/// saved, or when the person taps the Settings row.
@riverpod
class NotificationPermissionController
    extends _$NotificationPermissionController {
  AppLifecycleListener? _lifecycle;
  bool _busy = false;

  @override
  Future<NotificationPermissionStatus> build() async {
    _lifecycle = AppLifecycleListener(
      onResume: () => unawaited(refreshStatus()),
    );
    ref.onDispose(() {
      _lifecycle?.dispose();
      _lifecycle = null;
    });
    return ref.read(notificationPermissionServiceProvider).status();
  }

  Future<void> refreshStatus() async {
    if (!ref.mounted || _busy) return;
    final next = await AsyncValue.guard(
      () => ref.read(notificationPermissionServiceProvider).status(),
    );
    if (!ref.mounted) return;
    state = next;
  }

  /// Asks the OS. With [onlyOnce], a person who was asked before is left alone.
  Future<void> requestPermission({bool onlyOnce = false}) async {
    if (_busy) return;
    _busy = true;
    try {
      final service = ref.read(notificationPermissionServiceProvider);
      final next = await AsyncValue.guard(() async {
        if (onlyOnce) {
          final now = await service.status();
          if (now.state != NotificationPermissionState.notAsked) return now;
        }
        return service.request();
      });
      if (!ref.mounted) return;
      state = next;
    } finally {
      _busy = false;
    }
  }

  Future<void> openSettings() =>
      ref.read(notificationPermissionServiceProvider).openSettings();
}
