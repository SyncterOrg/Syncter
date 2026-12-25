/// Notification permission states shown in Settings.
enum NotificationPermissionState { notAsked, allowed, refused, notNeeded }

/// Row copy and state for "Backup notifications".
class NotificationPermissionStatus {
  const NotificationPermissionStatus(this.state);

  const NotificationPermissionStatus.notAsked()
    : this(NotificationPermissionState.notAsked);

  const NotificationPermissionStatus.allowed()
    : this(NotificationPermissionState.allowed);

  const NotificationPermissionStatus.refused()
    : this(NotificationPermissionState.refused);

  const NotificationPermissionStatus.notNeeded()
    : this(NotificationPermissionState.notNeeded);

  final NotificationPermissionState state;

  bool get isAllowed => state == NotificationPermissionState.allowed;

  bool get needsAction =>
      state == NotificationPermissionState.notAsked ||
      state == NotificationPermissionState.refused;

  static const rowTitle = 'Backup notifications';

  String get rowSubtitle {
    switch (state) {
      case NotificationPermissionState.notAsked:
        return 'Off. See progress and results.';
      case NotificationPermissionState.refused:
        return "Off in your phone's settings.";
      case NotificationPermissionState.allowed:
        return 'On. Progress and results while backups run.';
      case NotificationPermissionState.notNeeded:
        return 'On. Results when backups finish.';
    }
  }

  /// Button label in Settings: TURN ON before asking, SETTINGS after refusal.
  String? get actionLabel {
    switch (state) {
      case NotificationPermissionState.notAsked:
        return 'Turn on';
      case NotificationPermissionState.refused:
        return 'Settings';
      case NotificationPermissionState.allowed:
      case NotificationPermissionState.notNeeded:
        return null;
    }
  }

  bool get opensSettings => state == NotificationPermissionState.refused;

  @override
  bool operator ==(Object other) =>
      other is NotificationPermissionStatus && other.state == state;

  @override
  int get hashCode => state.hashCode;

  @override
  String toString() => 'NotificationPermissionStatus($state)';
}
