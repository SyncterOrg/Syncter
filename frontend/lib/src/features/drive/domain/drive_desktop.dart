import 'package:flutter/foundation.dart' show TargetPlatform;

/// Which desktop the drive is shown on. [none] means no drive row (web, phones).
enum DriveDesktop { none, macos, windows, gnome, kde, linuxOther }

/// Maps a platform and its `XDG_CURRENT_DESKTOP` value to a [DriveDesktop].
DriveDesktop driveDesktopFor(
  TargetPlatform platform, {
  String? desktopEnvironment,
}) {
  switch (platform) {
    case TargetPlatform.macOS:
      return DriveDesktop.macos;
    case TargetPlatform.windows:
      return DriveDesktop.windows;
    case TargetPlatform.linux:
      // Same rule as the engine's mount step: a substring match, so
      // "ubuntu:GNOME" and "GNOME-Flashback" (which uses GNOME Files) count.
      final desktop = (desktopEnvironment ?? '').toUpperCase();
      if (desktop.contains('GNOME')) return DriveDesktop.gnome;
      if (desktop.contains('KDE')) return DriveDesktop.kde;
      return DriveDesktop.linuxOther;
    default:
      return DriveDesktop.none;
  }
}
