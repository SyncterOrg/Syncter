import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../data/notification_permission_service.dart';
import '../domain/notification_permission.dart';

part 'notification_permission_controller.g.dart';

/// Notification permission state for Settings and permission banners.
///
/// [build] only reads the current state. It never asks for permission:
/// notifications are asked after the first finished backup, or when the
/// person taps the Settings row.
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

  /// Asks the OS. Use after the first finished backup or from Settings.
  Future<void> requestPermission() async {
    if (_busy) return;
    _busy = true;
    try {
      final next = await AsyncValue.guard(
        () => ref.read(notificationPermissionServiceProvider).request(),
      );
      if (!ref.mounted) return;
      state = next;
    } finally {
      _busy = false;
    }
  }

  Future<void> openSettings() =>
      ref.read(notificationPermissionServiceProvider).openSettings();
}
