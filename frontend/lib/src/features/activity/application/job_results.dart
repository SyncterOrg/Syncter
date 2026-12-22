import 'package:flutter/widgets.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/notifications/local_notification_service.dart';
import '../../../core/notifications/root_navigator_key.dart';
import '../../../core/widgets/tone/tone_toast.dart';

part 'job_results.g.dart';

/// Reports the end of a background job.
///
/// The result appears as a toast over whatever screen is open, through the
/// app's root navigator. When the app is in the background it also posts an
/// OS notification with the same text.
@Riverpod(keepAlive: true)
class JobResults extends _$JobResults {
  int _nextNotificationId = 9000;

  /// How many results were reported. The history listens to it and refreshes.
  @override
  int build() => 0;

  /// Shows [message] as a toast and, in the background, as an OS notification.
  /// Never throws: a failed toast or notification is not the job's failure.
  Future<void> report({
    required String message,
    String? sub,
    required ToneToastType type,
    String? icon,
    String? actionLabel,
    VoidCallback? onAction,
  }) async {
    state++;
    try {
      _showToast(
        message: message,
        sub: sub,
        type: type,
        icon: icon,
        actionLabel: actionLabel,
        onAction: onAction,
      );
    } on Object catch (error) {
      debugPrint('[JobResults] toast failed: $error');
    }
    try {
      if (_isInBackground) {
        await _postNotification(message: message, sub: sub, type: type);
      }
    } on Object catch (error) {
      debugPrint('[JobResults] notification skipped: $error');
    }
  }

  bool get _isInBackground {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached;
  }

  void _showToast({
    required String message,
    String? sub,
    required ToneToastType type,
    String? icon,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    final context = rootToastAnchorKey.currentContext;
    if (context == null || !context.mounted) return;
    final hasAction = actionLabel != null && onAction != null;
    showToneToast(
      context,
      message: message,
      sub: sub,
      type: type,
      icon: icon,
      actionLabel: hasAction ? actionLabel : null,
      onAction: hasAction ? onAction : null,
    );
  }

  Future<void> _postNotification({
    required String message,
    String? sub,
    required ToneToastType type,
  }) async {
    final notifications = ref.read(localNotificationServiceProvider);
    if (!notifications.isSupported) return;
    if (!await notifications.canPostNotifications()) return;
    await notifications.showResult(
      notificationId: _nextNotificationId++,
      title: message,
      body: sub ?? '',
      success: type != ToneToastType.error && type != ToneToastType.warning,
    );
  }
}
